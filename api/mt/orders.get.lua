-- 功能：GET /api/mt/orders 美团采集订单列表（app 与扩展管理台共用，门店账号 JWT 鉴权）
-- middlewares=jwt;tenant;audit
-- request=[
--   {"name": "query@q", "type": "string", "default": ""},
--   {"name": "query@status", "type": "string", "default": ""},
--   {"name": "query@limit", "type": "string", "default": "1000"}
-- ]
-- description=返回本店采集订单（按购买时间倒序），支持关键字（订单号/酒店/房型/顾客/状态）与状态筛选；前端本地搜索时可不传 q
-- tags=mt-sync

local common = require("common").bind(ctx, json)
local sid = common.store()
if sid == nil then return end
sid = tonumber(sid)

local q = common.arg("q")
local status = common.arg("status")
local limit = tonumber(common.arg("limit")) or 1000
if limit < 1 or limit > 5000 then limit = 1000 end

-- 查询条件：门店隔离必带；q 对 ext_order_id/hotel/room_name/guest_name/status 模糊匹配
local cond = { store_id = sid }
if status ~= nil and status ~= "" then
    cond.status = tostring(status)
end

local res = state.orm().table({"mt_orders"})
    .where(cond)
    .order("purchase_time DESC, id DESC")
    .limit(limit)
    .find({}).exec("base", false)
if res.err ~= nil then
    ctx.json(500, {msg = "订单查询失败"})
    return
end

-- 关键字过滤（ORM like 多列 or 不可用时退化为内存过滤，单店订单量有限）
local kw = tostring(q or ""):lower()

-- 已分配信息：系统占用单（订单号 MT{美团单号}[-N]）→ 美团单号索引；房间号联名
local roomNoById = {}
local roomsRes = state.orm().table({"rooms"}).where({store_id = sid}).find({}).exec("base", false)
if roomsRes.err == nil then
    for _, r in ipairs(roomsRes.res or {}) do roomNoById[tostring(r.id)] = tostring(r.room_number or "") end
end
-- 美团单号可能是 mt-100001 / 9001500001 这类带数字后缀的形式，
-- 不能无条件剥掉末尾 -N（那会把它误还原成 mt / 90015000）。
-- 以本次返回的美团单号为准：优先整串匹配，才尝试剥掉多间房序号后缀。
local extKnown = {}
for _, row in ipairs(res.res or {}) do
    extKnown[tostring(row.ext_order_id or "")] = true
end

local linkedByExt = {}
-- map 条件 + Lua 过滤（raw where 有跨查询状态泄漏，勿用）
local linkedRes = state.orm().table({"orders"})
    .where({store_id = sid}).find({}).exec("base", false)
if linkedRes.err == nil then
    for _, o in ipairs(linkedRes.res or {}) do
        if tostring(o.order_no or ""):sub(1, 2) == "MT" then
        -- 订单号约定 MT{美团单号}[-N]；先整串命中，再考虑剥掉 -N
        local rest = o.order_no:match("^MT(.+)$")
        local ext = nil
        if rest ~= nil then
            if extKnown[rest] then
                ext = rest
            else
                local base = rest:match("^(.+)%-%d+$")
                if base ~= nil and extKnown[base] then ext = base end
            end
        end
        if ext ~= nil then
            local a = linkedByExt[ext]
            if a == nil then
                a = { rooms = {}, beds = {}, status = o.status, orderIds = {} }
                linkedByExt[ext] = a
            end
            a.orderIds[#a.orderIds + 1] = o.id
            local rn = roomNoById[tostring(o.room_id)] or tostring(o.room_id)
            if o.unit == "bed" then
                local shown = rn .. (o.bed_name ~= nil and o.bed_name ~= "" and ("-" .. o.bed_name) or "")
                a.beds[#a.beds + 1] = shown
            else
                a.rooms[#a.rooms + 1] = rn
            end
        end
        end
    end
end

local orders = {}
local total = 0
for _, row in ipairs(res.res or {}) do
    local tags = {}
    local ok, decoded = pcall(json.decode, row.tags or "[]")
    if ok and type(decoded) == "table" then tags = decoded end
    local o = {
        orderId = row.ext_order_id,
        hotel = row.hotel or "",
        roomName = row.room_name or "",
        roomCount = row.room_count,
        cancelPolicy = row.cancel_policy or "",
        checkIn = row.check_in or "",
        checkOut = row.check_out or "",
        nights = row.nights,
        basePrice = row.base_price ~= nil and tostring(row.base_price) or "",
        guestName = row.guest_name or "",
        guestPhone = row.guest_phone or "",
        status = row.status or "",
        tags = tags,
        purchaseTime = row.purchase_time or "",
        totalNight = row.total_night,
        refundedNight = row.refunded_night,
        firstSeenAt = row.first_seen_at,
        updatedAt = row.updated_at,
        assignment = linkedByExt[tostring(row.ext_order_id or "")] or nil
    }
    total = total + 1
    if kw ~= "" then
        local hay = table.concat({
            o.orderId, o.hotel, o.roomName, o.guestName, o.status,
            table.concat(tags, " ")
        }, " "):lower()
        if hay:find(kw, 1, true) then
            table.insert(orders, o)
        end
    else
        table.insert(orders, o)
    end
end

ctx.json(200, {total = total, orders = orders})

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
        updatedAt = row.updated_at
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

-- 功能：POST /api/mt/orders 手工新增美团订单（门店账号 JWT 鉴权）
-- middlewares=jwt;tenant;audit
--       场景：采集之外线下获得的美团订单（如电话/微信下单），在订单页「美团订单」
--       板块手工录入。按「门店+订单号」幂等 upsert：已存在则覆盖可变字段并保留 first_seen_at。
-- request=[
--   {"name": "json@orderId", "type": "string", "required": true},
--   {"name": "json@roomName", "type": "string"},
--   {"name": "json@roomCount", "type": "number"},
--   {"name": "json@checkIn", "type": "string"},
--   {"name": "json@checkOut", "type": "string"},
--   {"name": "json@nights", "type": "number"},
--   {"name": "json@basePrice", "type": "number"},
--   {"name": "json@guestName", "type": "string"},
--   {"name": "json@guestPhone", "type": "string"},
--   {"name": "json@status", "type": "string"},
--   {"name": "json@purchaseTime", "type": "string"}
-- ]
-- description=手工录入美团订单；订单号必填，重复提交按 upsert 覆盖，tags 标记「手动录入」
-- tags=mt-sync

local common = require("common").bind(ctx, json)
local mtassign = require("mtassign")
local sid = common.store()
if sid == nil then return end
sid = tonumber(sid)

local arg = common.arg

local extOrderId = tostring(arg("orderId") or ""):gsub("^%s+", ""):gsub("%s+$", "")
if extOrderId == "" then
    ctx.json(400, {msg = "订单号必填"})
    return
end

local function trimopt(v) 
    local s = tostring(v or ""):gsub("^%s+", ""):gsub("%s+$", "")
    return s
end
local function toint(v)
    if v == nil or v == "" then return nil end
    return math.floor(tonumber(v) or 0)
end
local function toprice(v)
    if v == nil or v == "" then return nil end
    return tonumber(v)
end

-- 归一日期 YYYY-MM-DD（扩展采集同款规则：MM-DD 补当前年，离店<入住加一年）
local function normDate(d, base)
    d = trimopt(d)
    if d:match("^%d%d%d%d%-") then return d end
    local m, day = d:match("^(%d%d)-(%d%d)$")
    if not m then return "" end
    local full = os.date("%Y") .. "-" .. m .. "-" .. day
    if base and full < base then
        full = tostring(tonumber(os.date("%Y")) + 1) .. "-" .. m .. "-" .. day
    end
    return full
end

local checkIn = normDate(arg("checkIn"))
local checkOut = normDate(arg("checkOut"), checkIn ~= "" and checkIn or nil)

-- 晚数缺省按日期差推算
local nights = toint(arg("nights"))
if nights == nil and checkIn ~= "" and checkOut ~= "" then
    local y1, m1, d1 = checkIn:match("^(%d+)-(%d+)-(%d+)")
    local y2, m2, d2 = checkOut:match("^(%d+)-(%d+)-(%d+)")
    if y1 and y2 then
        nights = math.max(0, math.floor((os.time({year = y2, month = m2, day = d2, hour = 12})
            - os.time({year = y1, month = m1, day = d1, hour = 12})) / 86400))
    end
end

local purchaseTime = trimopt(arg("purchaseTime"))
if purchaseTime == "" then purchaseTime = os.date("%Y-%m-%d %H:%M:%S") end
local tagsJson = '["手动录入"]'

-- 幂等 upsert：按 (store_id, ext_order_id)
local found = state.orm().table({"mt_orders"})
    .where({store_id = sid, ext_order_id = extOrderId}).first({}).exec("base", false)
local exists = found.err == nil and type(found.res) == "table" and next(found.res) ~= nil

local row
if exists then
    local old = found.res[1] or found.res
    state.orm().table({"mt_orders"})
        .where({id = old.id})
        .update({
            room_name = trimopt(arg("roomName")) ~= "" and trimopt(arg("roomName")) or old.room_name,
            room_count = toint(arg("roomCount")) or old.room_count,
            check_in = checkIn ~= "" and checkIn or old.check_in,
            check_out = checkOut ~= "" and checkOut or old.check_out,
            nights = nights or old.nights,
            base_price = toprice(arg("basePrice")) or old.base_price,
            guest_name = trimopt(arg("guestName")) ~= "" and trimopt(arg("guestName")) or old.guest_name,
            guest_phone = trimopt(arg("guestPhone")) ~= "" and trimopt(arg("guestPhone")) or old.guest_phone,
            status = trimopt(arg("status")) ~= "" and trimopt(arg("status")) or old.status,
            purchase_time = purchaseTime,
            updated_at = os.date("%Y-%m-%d %H:%M:%S")
        })
        .exec("base", false)
    local after = state.orm().table({"mt_orders"}).where({id = old.id}).first({}).exec("base")
    row = (after.err == nil and next(after.res or {}) ~= nil) and (after.res[1] or after.res) or old
else
    local created = state.orm().table({"mt_orders"})
        .create({
            store_id = sid,
            ext_order_id = extOrderId,
            room_name = trimopt(arg("roomName")),
            room_count = toint(arg("roomCount")),
            check_in = checkIn,
            check_out = checkOut,
            nights = nights,
            base_price = toprice(arg("basePrice")),
            guest_name = trimopt(arg("guestName")),
            guest_phone = trimopt(arg("guestPhone")),
            status = trimopt(arg("status")),
            tags = tagsJson,
            purchase_time = purchaseTime
        })
        .exec("base")
    if created.err ~= nil or created.res == nil then
        ctx.json(500, {msg = "订单写入失败"})
        return
    end
    row = created.res
end

-- 自动分房：按房型 + 当前空房推算分配并写入占用订单（best-effort，失败不影响订单本身）
local assignment = mtassign.assignOne(row, sid, state.orm(), json)

ctx.json(200, {
    msg = exists and "订单已更新" or "订单已创建",
    created = not exists,
    assignment = {
        ok = assignment.ok,
        action = assignment.action,
        rooms = assignment.rooms,
        beds = assignment.beds,
        pendingClean = assignment.pendingClean or {},
        reason = assignment.reason or ""
    },
    order = {
        orderId = row.ext_order_id,
        roomName = row.room_name or "",
        roomCount = row.room_count,
        checkIn = row.check_in or "",
        checkOut = row.check_out or "",
        nights = row.nights,
        basePrice = row.base_price ~= nil and tostring(row.base_price) or "",
        guestName = row.guest_name or "",
        guestPhone = row.guest_phone or "",
        status = row.status or "",
        purchaseTime = row.purchase_time or ""
    }
})

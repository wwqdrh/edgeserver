-- 功能：POST /api/ext/orders/sync 扩展批量上报美团采集订单（门店账号 JWT 鉴权）
-- middlewares=jwt;tenant;audit
--       鉴权与 app 完全一致：扩展用门店账号登录（/api/staff/auth/login），
--       带 storeapp: <accessToken> 头；tenant 中间件按 claims.user.store_id 注入门店
--       body 由 common.body() 读原始 JSON（嵌套数组经 ctx.req 声明不可靠）：
--       { orders: [ { orderId, hotel?, roomName?, roomCount?, cancelPolicy?, checkIn?, checkOut?,
--                     nights?, basePrice?, guestName?, status?, tags?, purchaseTime?,
--                     totalNight?, refundedNight? } ] }
-- description=按「门店+美团订单号」幂等 upsert（重复上报安全），新单 insert、已存在单覆盖可变字段并保留 first_seen_at
-- tags=mt-sync

local common = require("common").bind(ctx, json)
local sid = common.store()                  -- jwt;tenant 注入 store_id，未登录已响应 401
if sid == nil then return end
sid = tonumber(sid)

local body = common.body(ctx, json)
local orders = body.orders
-- 测试框架传嵌套数组时是 JSON 字符串；扩展实际请求是真数组，两种都兼容
if type(orders) == "string" then
    local ok, decoded = pcall(json.decode, orders)
    orders = ok and decoded or nil
end
if type(orders) ~= "table" or #orders == 0 then
    ctx.json(400, {msg = "orders 数组必填"})
    return
end

-- 归一日期：YYYY-MM-DD 原样；MM-DD 补当前年（扩展采集只含月日）
-- 跨年订单兜底：退宿日期 < 入住日期时给退宿加一年
local function normDate(d, base)
    d = tostring(d or "")
    if d:match("^%d%d%d%d%-") then return d end
    local m, day = d:match("^(%d%d)-(%d%d)$")
    if not m then return "" end
    local full = os.date("%Y") .. "-" .. m .. "-" .. day
    if base and full < base then
        full = tostring(tonumber(os.date("%Y")) + 1) .. "-" .. m .. "-" .. day
    end
    return full
end

local function toint(v)
    if v == nil or v == "" then return nil end
    return tonumber(v)
end

local function toprice(v)
    if v == nil or v == "" then return nil end
    return tonumber(v)
end

local stat = { received = 0, added = 0, updated = 0, skipped = 0 }

for _, order in ipairs(orders) do
    stat.received = stat.received + 1
    if type(order) ~= "table" or order.orderId == nil or tostring(order.orderId) == "" then
        stat.skipped = stat.skipped + 1
    else
        local extOrderId = tostring(order.orderId)
        local tagsJson = "[]"
        if type(order.tags) == "table" then
            local ok, encoded = pcall(json.encode, order.tags)
            if ok then tagsJson = encoded end
        end

        local checkIn = normDate(order.checkIn)
        local checkOut = normDate(order.checkOut, checkIn ~= "" and checkIn or nil)

        -- 幂等 upsert：按 (store_id, ext_order_id) 查 → update / create
        local found = state.orm().table({"mt_orders"})
            .where({store_id = sid, ext_order_id = extOrderId}).first({}).exec("base", false)
        local exists = found.err == nil and type(found.res) == "table" and next(found.res) ~= nil

        if exists then
            local row = found.res[1] or found.res
            state.orm().table({"mt_orders"})
                .where({id = row.id})
                .update({
                    hotel = tostring(order.hotel or row.hotel or ""),
                    room_name = tostring(order.roomName or row.room_name or ""),
                    room_count = toint(order.roomCount) or row.room_count,
                    cancel_policy = tostring(order.cancelPolicy or row.cancel_policy or ""),
                    check_in = checkIn ~= "" and checkIn or row.check_in,
                    check_out = checkOut ~= "" and checkOut or row.check_out,
                    nights = toint(order.nights) or row.nights,
                    base_price = toprice(order.basePrice) or row.base_price,
                    guest_name = tostring(order.guestName or row.guest_name or ""),
                    status = tostring(order.status or row.status or ""),
                    tags = type(order.tags) == "table" and tagsJson or row.tags,
                    purchase_time = tostring(order.purchaseTime or row.purchase_time or ""),
                    total_night = toint(order.totalNight) or row.total_night,
                    refunded_night = toint(order.refundedNight) or row.refunded_night,
                    updated_at = os.date("%Y-%m-%d %H:%M:%S")
                })
                .exec("base", false)
            stat.updated = stat.updated + 1
        else
            local created = state.orm().table({"mt_orders"})
                .create({
                    store_id = sid,
                    ext_order_id = extOrderId,
                    hotel = tostring(order.hotel or ""),
                    room_name = tostring(order.roomName or ""),
                    room_count = toint(order.roomCount),
                    cancel_policy = tostring(order.cancelPolicy or ""),
                    check_in = checkIn,
                    check_out = checkOut,
                    nights = toint(order.nights),
                    base_price = toprice(order.basePrice),
                    guest_name = tostring(order.guestName or ""),
                    status = tostring(order.status or ""),
                    tags = tagsJson,
                    purchase_time = tostring(order.purchaseTime or ""),
                    total_night = toint(order.totalNight),
                    refunded_night = toint(order.refundedNight)
                })
                .exec("base")
            if created.err ~= nil or created.res == nil then
                stat.skipped = stat.skipped + 1
            else
                stat.added = stat.added + 1
            end
        end
    end
end

ctx.json(200, {msg = "订单同步完成", stat = stat})

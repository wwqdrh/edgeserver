-- 功能：GET /api/refunds/preview 本门店部分退款金额预览（不落库不改单）
-- middlewares=jwt;tenant;audit
-- request=[
--   {"name": "query@order_id", "type": "int", "required": true},
--   {"name": "query@actual_check_out_date", "type": "string", "required": true}
-- ]
-- description=按本门店订单与实际退房日预览 refundAmount/actualNights/originalNights
-- tags=refund

local common = require("common").bind(ctx, json)
local arg = common.arg
local sid = common.store()
if sid == nil then return end
sid = tonumber(sid)

local orderId = tonumber(arg("order_id"))
local actual = arg("actual_check_out_date")
if orderId == nil or actual == nil or actual == "" then
    ctx.json(400, {msg = "order_id 与 actual_check_out_date 必填"})
    return
end

local row = state.orm().table({"orders"}).where({store_id = sid, id = orderId}).find({}).exec("base")
if row.err ~= nil or next(row.res) == nil then
    ctx.json(400, {msg = "订单不存在"})
    return
end
local order = row.res[1]

local function tots(s)
    local y, m, d = string.match(s or "", "^(%d+)-(%d+)-(%d+)$")
    if not y then return 0 end
    return os.time({year = tonumber(y), month = tonumber(m), day = tonumber(d), hour = 12})
end
local function nightsOf(a, b) return math.floor((b - a) / 86400 + 0.5) end
local function round2(x) return math.floor((x or 0) * 100 + 0.5) / 100 end

local originalNights = nightsOf(tots(order.check_in_date), tots(order.check_out_date))
local actualNights = nightsOf(tots(order.check_in_date), tots(actual))
local amount = tonumber(order.amount) or 0
local refundAmount = 0
if originalNights > 0 and amount > 0 then
    refundAmount = round2(amount * (1 - actualNights / originalNights))
end

ctx.json(200, {msg = "查询成功", data = {
    refundAmount = refundAmount,
    actualNights = actualNights,
    originalNights = originalNights,
    originalAmount = amount
}})

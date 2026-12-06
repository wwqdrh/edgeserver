-- 功能：GET /api/analytics/order-summary?start=&end= 本门店订单区间汇总（总额/净收入/退款/均值/入住晚数，复刻 getOrderSummary 双口径）
-- middlewares=jwt;tenant;audit
-- request=[
--   {"name": "query@start", "type": "string"},
--   {"name": "query@end", "type": "string"}
-- ]
-- description=本门店区间汇总：totalOrders/netIncome(总额-未取消订单退款和)/totalRefund/avgAmount/occupancyNights
-- tags=analytics

local common = require("common").bind(ctx, json)
local arg = common.arg
local sid = common.store()
if sid == nil then return end
sid = tonumber(sid)

local function round2(x) return math.floor((x or 0) * 100 + 0.5) / 100 end
local function roundi(x) return math.floor((x or 0) + 0.5) end
local function tots(s)
    local y, m, d = string.match(s or "", "^(%d+)-(%d+)-(%d+)$")
    if not y then return 0 end
    return os.time({year = tonumber(y), month = tonumber(m), day = tonumber(d), hour = 12})
end
local function nightsOf(a, b) return math.floor((b - a) / 86400 + 0.5) end

local start = arg("start")
local endDate = arg("end")
local hasRange = start ~= nil and start ~= "" and endDate ~= nil and endDate ~= ""

local ordersRes = state.orm().table({"orders"}).where({store_id = sid}).order("id ASC").find({}).exec("base")
local refundsRes = state.orm().table({"refunds"}).where({store_id = sid}).find({}).exec("base")
if ordersRes.err ~= nil or refundsRes.err ~= nil then
    ctx.json(400, {msg = "订单汇总统计失败"})
    return
end

-- 订单：区间重叠过滤（check_in <= end 且 check_out >= start）
local inRange = {}
for _, o in ipairs(ordersRes.res or {}) do
    if not hasRange or (o.check_in_date <= endDate and o.check_out_date >= start) then
        inRange[#inRange + 1] = o
    end
end

-- 退款：按 created_at 日期落入区间过滤
local refundsInRange = {}
for _, r in ipairs(refundsRes.res or {}) do
    local createdDate = string.sub(r.created_at or "", 1, 10)
    if not hasRange or (createdDate >= start and createdDate <= endDate) then
        refundsInRange[#refundsInRange + 1] = r
    end
end

local totalOrders = #inRange
local totalAmount, occupancyNights = 0, 0
local activeIds = {}
for _, o in ipairs(inRange) do
    if o.status ~= "cancelled" then
        activeIds[tonumber(o.id)] = true
        totalAmount = totalAmount + (tonumber(o.amount) or 0)
        occupancyNights = occupancyNights + nightsOf(tots(o.check_in_date), tots(o.check_out_date))
    end
end
local activeCount = 0
for _ in pairs(activeIds) do activeCount = activeCount + 1 end

local totalRefund = 0
local partialRefundForActive = 0
for _, r in ipairs(refundsInRange) do
    local amt = tonumber(r.refund_amount) or 0
    totalRefund = totalRefund + amt
    if activeIds[tonumber(r.order_id)] then
        partialRefundForActive = partialRefundForActive + amt
    end
end

ctx.json(200, {msg = "查询成功", data = {
    totalOrders = totalOrders,
    totalAmount = round2(totalAmount),
    completedOrders = (function()
        local n = 0
        for _, o in ipairs(inRange) do
            if o.status == "checked_out" then n = n + 1 end
        end
        return n
    end)(),
    refundCount = #refundsInRange,
    netIncome = round2(totalAmount - partialRefundForActive),
    totalRefund = round2(totalRefund),
    avgAmount = activeCount > 0 and roundi(totalAmount / activeCount) or 0,
    occupancyNights = occupancyNights
}})

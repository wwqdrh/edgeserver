-- 功能：GET /api/analytics/income-trend 收入走势（区间 start/end + 粒度 period，兼容旧 days 参数）
-- middlewares=jwt;tenant;audit
-- request=[
--   {"name": "query@start", "type": "string"},
--   {"name": "query@end", "type": "string"},
--   {"name": "query@period", "type": "string", "default": "daily"},
--   {"name": "query@days", "type": "int", "default": "7"}
-- ]
-- description=毛收入按入住晚数分摊到每天（排除已取消），退款按订单均摊进各晚，netAmount = amount - refund；
--             传 start/end 按区间（check_in<=end 且 check_out>=start），否则回退近 days 天；period=daily|weekly|monthly
-- tags=analytics

local common = require("common").bind(ctx, json)
local arg = common.arg
local sid = common.store()
if sid == nil then return end
sid = tonumber(sid)

local function round2(x) return math.floor((x or 0) * 100 + 0.5) / 100 end
local function tots(s)
    local y, m, d = string.match(s or "", "^(%d+)-(%d+)-(%d+)$")
    if not y then return 0 end
    return os.time({year = tonumber(y), month = tonumber(m), day = tonumber(d), hour = 12})
end
local function nightsOf(a, b) return math.floor((b - a) / 86400 + 0.5) end
local function dayStr(t) return os.date("%Y-%m-%d", t) end

-- 与前端 local 实现一致的年内第 N 周 key（ceil(dayOfYear/7)，非严格 ISO 周）
local function weekKey(s)
    local y = tonumber(string.match(s, "^(%d+)"))
    local dayOfYear = math.floor((tots(s) - tots(y .. "-01-01")) / 86400 + 0.5) + 1
    local weekNum = math.ceil(dayOfYear / 7)
    return string.format("%d-W%02d", y, weekNum)
end

local start = arg("start")
local endDate = arg("end")
local hasRange = start ~= nil and start ~= "" and endDate ~= nil and endDate ~= ""
local period = tostring(arg("period") or "daily")
if period ~= "daily" and period ~= "weekly" and period ~= "monthly" then period = "daily" end

local ordersRes = state.orm().table({"orders"}).where({store_id = sid}).find({}).exec("base")
local refundsRes = state.orm().table({"refunds"}).where({store_id = sid}).find({}).exec("base")
if ordersRes.err ~= nil or refundsRes.err ~= nil then
    ctx.json(400, {msg = "收入走势统计失败"})
    return
end

-- 每订单退款总额（仅未取消订单参与；与 local 口径一致，退款不按日期过滤）
local refundByOrder = {}
for _, r in ipairs(refundsRes.res or {}) do
    refundByOrder[tonumber(r.order_id)] = (refundByOrder[tonumber(r.order_id)] or 0) + (tonumber(r.refund_amount) or 0)
end

-- 按天分摊：dateMap[day] = { amount, refundAmount, count }
local dateMap = {}
for _, o in ipairs(ordersRes.res or {}) do
    if o.status ~= "cancelled" then
        if not hasRange or (o.check_in_date <= endDate and o.check_out_date >= start) then
            local amount = tonumber(o.amount) or 0
            local refund = refundByOrder[tonumber(o.id)] or 0
            local netAmount = amount - refund
            if netAmount > 0 then
                local nights = nightsOf(tots(o.check_in_date), tots(o.check_out_date))
                if nights > 0 then
                    local dailyAmount = amount / nights
                    local dailyRefund = refund / nights
                    local cur = tots(o.check_in_date)
                    local last = tots(o.check_out_date)
                    while cur < last do
                        local day = dayStr(cur)
                        local inBucket = not hasRange or (day >= start and day <= endDate)
                        if inBucket then
                            local slot = dateMap[day]
                            if slot == nil then
                                slot = { amount = 0, refundAmount = 0, count = 0 }
                                dateMap[day] = slot
                            end
                            slot.amount = slot.amount + dailyAmount
                            slot.refundAmount = slot.refundAmount + dailyRefund
                            slot.count = slot.count + 1
                        end
                        cur = cur + 86400
                    end
                end
            end
        end
    end
end

local function sortedKeys(t)
    local keys = {}
    for k in pairs(t) do keys[#keys + 1] = k end
    table.sort(keys)
    return keys
end

local function bucketLabel(k)
    if period == "daily" then return string.sub(k, 6)          -- MM-DD
    elseif period == "weekly" then return k                     -- YYYY-Wnn
    else return string.sub(k, 1, 7) end                         -- YYYY-MM
end

local out = {}
if hasRange then
    -- 按周期聚合（daily 即原天 key；weekly/monthly 先归组再排序）
    local grouped = {}
    for _, day in ipairs(sortedKeys(dateMap)) do
        local k = period == "daily" and day
            or period == "weekly" and weekKey(day)
            or string.sub(day, 1, 7)
        local slot = grouped[k]
        if slot == nil then
            slot = { amount = 0, refundAmount = 0, count = 0 }
            grouped[k] = slot
        end
        slot.amount = slot.amount + dateMap[day].amount
        slot.refundAmount = slot.refundAmount + dateMap[day].refundAmount
        slot.count = slot.count + dateMap[day].count
    end
    for _, k in ipairs(sortedKeys(grouped)) do
        local g = grouped[k]
        out[#out + 1] = {
            label = bucketLabel(k),
            amount = round2(g.amount),
            count = g.count,
            refundAmount = round2(g.refundAmount),
            netAmount = round2(g.amount - g.refundAmount)
        }
    end
else
    -- 旧参数兼容：未传 start/end 时回退近 days 天（含空桶，长度恒为 days）
    local days = tonumber(arg("days")) or 7
    if days < 1 then days = 1 end
    for i = days - 1, 0, -1 do
        local day = dayStr(os.time() - i * 86400)
        local slot = dateMap[day]
        local amount = slot and slot.amount or 0
        local refund = slot and slot.refundAmount or 0
        out[#out + 1] = {
            label = bucketLabel(day),
            amount = round2(amount),
            count = slot and slot.count or 0,
            refundAmount = round2(refund),
            netAmount = round2(amount - refund)
        }
    end
end

ctx.json(200, {msg = "查询成功", data = out})

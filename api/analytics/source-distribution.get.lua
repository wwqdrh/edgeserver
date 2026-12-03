-- 功能：GET /api/analytics/source-distribution?start=&end= 本门店渠道来源分布（排除已取消订单）
-- middlewares=jwt;tenant;audit
-- request=[
--   {"name": "query@start", "type": "string"},
--   {"name": "query@end", "type": "string"}
-- ]
-- description=本门店来源分布 [{key,label,count,amount}]；start/end 传入时取与区间重叠的订单（check_in<=end 且 check_out>=start）
-- tags=analytics

local common = require("common").bind(ctx, json)
local arg = common.arg
local sid = common.store()
if sid == nil then return end
sid = tonumber(sid)

local function round2(x) return math.floor((x or 0) * 100 + 0.5) / 100 end

local start = arg("start")
local endDate = arg("end")
local hasRange = start ~= nil and start ~= "" and endDate ~= nil and endDate ~= ""

local ordersRes = state.orm().table({"orders"}).where({store_id = sid}).order("id ASC").find({}).exec("base")
if ordersRes.err ~= nil then
    ctx.json(400, {msg = "来源分布统计失败"})
    return
end

local map = {}
local orderKeys = {}
for _, o in ipairs(ordersRes.res or {}) do
    if o.status ~= "cancelled" then
        if not hasRange or (o.check_in_date <= endDate and o.check_out_date >= start) then
            local key = o.source or "walk_in"
            if key == "" then key = "walk_in" end
            if map[key] == nil then
                map[key] = {key = key, count = 0, amount = 0}
                orderKeys[#orderKeys + 1] = key
            end
            map[key].count = map[key].count + 1
            map[key].amount = map[key].amount + (tonumber(o.amount) or 0)
        end
    end
end

local labels = {
    walk_in = "门店", online = "线上", phone = "电话", ota = "OTA",
    meituan = "美团", ctrip = "携程", fliggy = "飞猪", minsu = "民宿",
    airbnb = "Airbnb", other = "其他"
}

table.sort(orderKeys)
local list = {}
for _, key in ipairs(orderKeys) do
    local item = map[key]
    list[#list + 1] = {
        key = key,
        label = labels[key] or key,
        count = item.count,
        amount = round2(item.amount)
    }
end
ctx.json(200, {msg = "查询成功", data = list})

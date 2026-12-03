-- 功能：GET /api/analytics/income-trend?days=7 本门店收入走势（近 N 天按晚分摊，非取消订单）
-- middlewares=jwt;tenant;audit
-- request=[
--   {"name": "query@days", "type": "int", "default": 7}
-- ]
-- description=本门店近 days 天每日 income（当日为入住晚的订单 amount/晚数 求和）与 orders（当日有入住晚的订单数），由远及近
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

local days = tonumber(arg("days")) or 7
if days < 1 then days = 1 end

local ordersRes = state.orm().table({"orders"}).where({store_id = sid}).find({}).exec("base")
if ordersRes.err ~= nil then
    ctx.json(400, {msg = "收入走势统计失败"})
    return
end

local list = {}
for i = days - 1, 0, -1 do
    local d = os.date("%Y-%m-%d", os.time() - i * 86400)
    local income, count = 0, 0
    for _, o in ipairs(ordersRes.res or {}) do
        if o.status ~= "cancelled" and o.check_in_date <= d and o.check_out_date > d then
            local n = nightsOf(tots(o.check_in_date), tots(o.check_out_date))
            if n > 0 then
                income = income + ((tonumber(o.amount) or 0) / n)
                count = count + 1
            end
        end
    end
    list[#list + 1] = {date = d, income = round2(income), orders = count}
end
ctx.json(200, {msg = "查询成功", data = list})

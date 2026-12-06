-- @desc 手动触发订单状态自动流转（superadmin 服务函数）：按门店设置的入住/退房时间推进到点订单。
--       运维用途：排查流转问题 / 强制重放；支持注入 date/time 便于验证时间边界。
-- @param store_id number 门店 ID（必填；e2e 测试框架无法传嵌套 params，兼容顶层平铺）
-- @param date string 可选，覆盖今日日期 "YYYY-MM-DD"（默认服务器当天）
-- @param time string 可选，覆盖当前时间 "HH:mm"（默认服务器当前时刻）
-- @result 返回 {data = {checked_in, checked_out, dirty_rooms}}
local state = require("state")

local params = ctx.req("params") or {}
-- e2e 测试框架无法传嵌套 params，兼容顶层平铺
for _, k in ipairs({ "store_id", "date", "time" }) do
    if params[k] == nil then
        local v = ctx.req(k)
        if v ~= nil then params[k] = v end
    end
end

local sid = tonumber(params.store_id)
if sid == nil then
    ctx.json(400, {msg = "store_id 不能为空"})
    return
end

local autostatus = require("autostatus")
local stats = autostatus.run(sid, params.date, params.time)
if stats.err ~= nil then
    ctx.json(400, {msg = "自动流转执行失败", detail = stats.err})
    return
end
ctx.json(200, {data = stats})

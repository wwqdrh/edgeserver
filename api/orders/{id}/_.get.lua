-- 功能：GET /api/orders/{id} 本门店订单详情（不存在/跨门店均返回 400 订单不存在）
-- middlewares=jwt;tenant;audit
-- request=[]
-- description=按 ID 获取本门店单条订单
-- tags=order

local common = require("common").bind(ctx, json)
local arg = common.arg
local sid = common.store()
if sid == nil then return end
sid = tonumber(sid)

local id = tonumber(arg("id"))
if id == nil then
    ctx.json(400, {msg = "无效的订单ID"})
    return
end
local res = state.orm().table({"orders"}).where({store_id = sid, id = id}).find({}).exec("base")
if res.err ~= nil or next(res.res) == nil then
    ctx.json(400, {msg = "订单不存在"})
    return
end
-- find 正常返回数组；兼容个别实现返回单对象的情况，避免 data 丢失
ctx.json(200, {msg = "查询成功", data = res.res[1] or res.res})

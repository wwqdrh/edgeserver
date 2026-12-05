-- 功能：POST /api/mt/orders/clear 清空本门店全部美团采集订单（门店账号 JWT 鉴权）
-- middlewares=jwt;tenant;audit
-- request=[]
-- description=删除本门店 mt_orders 全部记录（用于清库后从美团后台完全重新拉取全量订单）；
--             扩展本地缓存由前端另行发 MT_ORDER_CLEAR 消息清理，接口只管服务端库
-- tags=mt-sync

local common = require("common").bind(ctx, json)
local sid = common.store()
if sid == nil then return end
sid = tonumber(sid)

-- 先统计（给前端展示删除条数），再整店删除
local cnt = state.orm()
    .table({"mt_orders"})
    .where({store_id = sid})
    .count({})
    .exec("base")
if cnt.err ~= nil then
    ctx.json(500, {msg = "订单统计失败"})
    return
end

local res = state.orm().table({"mt_orders"}).delete({{store_id = sid}}).exec("base")
if res.err ~= nil then
    ctx.json(500, {msg = "订单清空失败"})
    return
end

ctx.json(200, {msg = "订单已清空", deleted = cnt.res.count})

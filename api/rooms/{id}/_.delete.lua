-- 功能：DELETE /api/rooms/{id} 删除房间（本门店内存在 booked/checked_in 活跃订单时拒绝）
-- middlewares=jwt;tenant;audit
-- request=[]
-- description=删除本门店房间；存在未完成订单时返回 400
-- tags=room

local common = require("common").bind(ctx, json)
local arg = common.arg
local sid = common.store()
if sid == nil then return end
sid = tonumber(sid)

local id = tonumber(arg("id"))
if id == nil then
    ctx.json(400, {msg = "无效的房间ID"})
    return
end

local row = state.orm().table({"rooms"}).where({store_id = sid, id = id}).find({}).exec("base")
if row.err ~= nil or next(row.res) == nil then
    ctx.json(400, {msg = "房间不存在"})
    return
end

local cnt = state.orm()
    .table({"orders"})
    .where({"room_id = ? AND store_id = ? AND status IN ('booked', 'checked_in')", id, sid})
    .count({})
    .exec("base")
if cnt.err ~= nil then
    ctx.json(400, {msg = "房间删除失败"})
    return
end
if cnt.res.count > 0 then
    ctx.json(400, {msg = "该房间存在未完成订单，无法删除"})
    return
end

local res = state.orm().table({"rooms"}).delete({{id = id, store_id = sid}}).exec("base")
if res.err ~= nil then
    ctx.json(400, {msg = "房间删除失败"})
    return
end
ctx.json(200, {msg = "房间删除成功"})

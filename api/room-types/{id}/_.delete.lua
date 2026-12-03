-- 功能：DELETE /api/room-types/{id} 删除房型（本门店内被房间引用时拒绝）
-- middlewares=jwt;tenant;audit
-- request=[]
-- description=删除本门店房型；该房型下仍有房间时返回 400
-- tags=room-type

local common = require("common").bind(ctx, json)
local arg = common.arg
local sid = common.store()
if sid == nil then return end
sid = tonumber(sid)

local id = tonumber(arg("id"))
if id == nil then
    ctx.json(400, {msg = "无效的房型ID"})
    return
end

local row = state.orm().table({"room_types"}).where({store_id = sid, id = id}).find({}).exec("base")
if row.err ~= nil or next(row.res) == nil then
    ctx.json(400, {msg = "房型不存在"})
    return
end

local cnt = state.orm().table({"rooms"}).where({store_id = sid, room_type_id = id}).count({}).exec("base")
if cnt.err ~= nil then
    ctx.json(400, {msg = "房型删除失败"})
    return
end
if cnt.res.count > 0 then
    ctx.json(400, {msg = "该房型下仍有房间，无法删除"})
    return
end

local res = state.orm().table({"room_types"}).delete({{id = id, store_id = sid}}).exec("base")
if res.err ~= nil then
    ctx.json(400, {msg = "房型删除失败"})
    return
end
ctx.json(200, {msg = "房型删除成功"})

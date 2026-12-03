-- 功能：GET /api/room-types 本门店房型全量列表（不分页，按 id 升序）
-- middlewares=jwt;tenant;audit
-- request=[]
-- description=获取当前门店全部房型列表
-- tags=room-type

local common = require("common").bind(ctx, json)
local sid = common.store()
if sid == nil then return end
sid = tonumber(sid)

local res = state.orm()
    .table({"room_types"})
    .where({store_id = sid})
    .order("id ASC")
    .find({})
    .exec("base")

if res.err ~= nil then
    ctx.json(400, {msg = "房型列表查询失败"})
    return
end
-- find 返回数组，列表接口返回全部房型；只取 res.res[1] 会丢掉其余记录
ctx.json(200, {msg = "查询成功", data = res.res})

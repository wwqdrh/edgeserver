-- 功能：GET /api/refunds 本门店退款记录全量列表（按 created_at 倒序）
-- middlewares=jwt;tenant;audit
-- request=[]
-- description=获取本门店全部退款记录，created_at DESC
-- tags=refund

local common = require("common").bind(ctx, json)
local sid = common.store()
if sid == nil then return end
sid = tonumber(sid)

local res = state.orm()
    .table({"refunds"})
    .where({store_id = sid})
    .find({})
    .exec("base")

if res.err ~= nil then
    ctx.json(400, {msg = "退款列表查询失败"})
    return
end

-- 契约要求 created_at DESC（同秒按 id DESC）；当前 libstate 的 order 链未生效，改在 lua 侧稳定排序
local list = res.res or {}
table.sort(list, function(a, b)
    local ac = tonumber(a.created_at) or 0
    local bc = tonumber(b.created_at) or 0
    if ac == bc then return (tonumber(a.id) or 0) > (tonumber(b.id) or 0) end
    return ac > bc
end)
ctx.json(200, {msg = "查询成功", data = list})

-- 功能：GET /api/rooms 本门店房间全量列表（beds JSON TEXT 解析为数组，标准房 beds 为 null）
-- middlewares=jwt;tenant;audit
-- request=[]
-- description=获取当前门店全部房间列表，beds 转数组返回
-- tags=room

local common = require("common").bind(ctx, json)
local sid = common.store()
if sid == nil then return end
sid = tonumber(sid)

local res = state.orm()
    .table({"rooms"})
    .where({store_id = sid})
    .order("id ASC")
    .find({})
    .exec("base")

if res.err ~= nil then
    ctx.json(400, {msg = "房间列表查询失败"})
    return
end

local list = {}
for _, r in ipairs(res.res or {}) do
    if r.beds ~= nil and r.beds ~= "" then
        local ok, arr = pcall(json.decode, r.beds)
        if ok and type(arr) == "table" and next(arr) ~= nil then
            r.beds = arr
        else
            r.beds = nil
        end
    else
        r.beds = nil
    end
    list[#list + 1] = r
end
ctx.json(200, {msg = "查询成功", data = list})

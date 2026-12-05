-- 功能：PUT /api/room-types/{id} 修改房型（部分更新，门店内名称唯一校验；跨门店 id 一律「不存在」）
-- middlewares=jwt;tenant;audit
-- request=[
--   {"name": "json@name", "type": "string"},
--   {"name": "json@price", "type": "number"},
--   {"name": "json@capacity", "type": "int"},
--   {"name": "json@description", "type": "string"},
--   {"name": "json@mode", "type": "string"}
-- ]
-- description=更新本门店房型字段（name/price/capacity/description/mode，部分更新）
-- tags=room-type

local common = require("common").bind(ctx, json)
local arg = common.arg
local sid = common.store()
if sid == nil then return end
sid = tonumber(sid)

local id = tonumber(arg("id"))
local row = state.orm().table({"room_types"}).where({store_id = sid, id = id}).find({}).exec("base")
if row.err ~= nil or next(row.res) == nil then
    ctx.json(400, {msg = "房型不存在"})
    return
end

local updates = {}
if (arg("name") ~= nil) then
    local name = arg("name")
    if name == nil or name == "" then
        ctx.json(400, {msg = "房型名称必填"})
        return
    end
    local dup = state.orm().table({"room_types"}).where({store_id = sid, name = name}).find({}).exec("base")
    if dup.err == nil and next(dup.res) ~= nil and tonumber(dup.res[1].id) ~= id then
        ctx.json(400, {msg = "房型名称已存在"})
        return
    end
    updates[#updates + 1] = {name = name}
end
if (arg("price") ~= nil) then updates[#updates + 1] = {price = tonumber(arg("price")) or 0} end
if (arg("capacity") ~= nil) then updates[#updates + 1] = {capacity = tonumber(arg("capacity")) or 2} end
if (arg("description") ~= nil) then updates[#updates + 1] = {description = arg("description") or ""} end
if (arg("mode") ~= nil) then updates[#updates + 1] = {mode = arg("mode") == "bed" and "bed" or "room"} end

if #updates == 0 then
    ctx.json(200, {msg = "未修改任何字段", data = row.res[1]})
    return
end

-- 合并更新字段并带上 updated_at；更新条件带 store_id 防越权
local patch = {}
for _, m in ipairs(updates) do
    for k, v in pairs(m) do patch[k] = v end
end
patch.updated_at = os.date("%Y-%m-%d %H:%M:%S")

local res = state.orm()
    .table({"room_types"})
    .where({store_id = sid, id = id})
    .update({patch})
    .exec("base")

if res.err ~= nil then
    ctx.json(400, {msg = "房型更新失败"})
    return
end

local fresh = state.orm().table({"room_types"}).where({store_id = sid, id = id}).find({}).exec("base")
ctx.json(200, {msg = "房型更新成功", data = fresh.res[1]})

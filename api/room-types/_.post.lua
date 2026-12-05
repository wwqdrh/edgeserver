-- 功能：POST /api/room-types 新增房型（门店内名称唯一校验）
-- middlewares=jwt;tenant;audit
-- request=[
--   {"name": "json@name", "type": "string"},
--   {"name": "json@price", "type": "number", "default": 0},
--   {"name": "json@capacity", "type": "int", "default": 2},
--   {"name": "json@description", "type": "string", "default": ""},
--   {"name": "json@mode", "type": "string", "default": "room"}
-- ]
-- description=创建房型（name 必填且门店内不可重复；mode=room 整房 / bed 床位房）
-- tags=room-type

local common = require("common").bind(ctx, json)
local arg = common.arg
local sid = common.store()
if sid == nil then return end
sid = tonumber(sid)

local name = arg("name")
if name == nil or name == "" then
    ctx.json(400, {msg = "房型名称必填"})
    return
end

-- 唯一性预检：门店内查重（组合唯一索引兜底）
local dup = state.orm().table({"room_types"}).where({store_id = sid, name = name}).find({}).exec("base")
if dup.err ~= nil then
    ctx.json(400, {msg = "房型查询失败"})
    return
end
if next(dup.res) ~= nil then
    ctx.json(400, {msg = "房型名称已存在"})
    return
end

local price = tonumber(arg("price")) or 0
local capacity = tonumber(arg("capacity")) or 2
local description = arg("description") or ""
-- 预订方式：bed=床位房（按床位预订），其余一律按整房处理
local mode = arg("mode") == "bed" and "bed" or "room"

local res = state.orm()
    .table({"room_types"})
    .create({{
        store_id = sid,
        name = name,
        price = price,
        capacity = capacity,
        description = description,
        mode = mode
    }})
    .exec("base")

if res.err ~= nil or next(res.res) == nil then
    ctx.json(400, {msg = "房型创建失败"})
    return
end
-- create 单行返回的是含自增 id 的行对象（不是数组），直接取 res.res；res.res[1] 会得到 nil
ctx.json(200, {msg = "房型创建成功", data = res.res})

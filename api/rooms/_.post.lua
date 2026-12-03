-- 功能：POST /api/rooms 新增房间（门店内房号唯一校验 + 床位名重复校验，beds 数组转 JSON 存储）
-- middlewares=jwt;tenant;audit
-- request=[
--   {"name": "json@room_number", "type": "string"},
--   {"name": "json@floor", "type": "int"},
--   {"name": "json@room_type_id", "type": "int"},
--   {"name": "json@base_status", "type": "string"},
--   {"name": "json@beds", "type": "[]string"}
-- ]
-- description=创建房间；beds 为 [{name,price}] 数组（青旅房），[]/缺省为标准房；房型须属于本门店
-- tags=room

local common = require("common").bind(ctx, json)
local arg = common.arg
local sid = common.store()
if sid == nil then return end
sid = tonumber(sid)

local roomNumber = arg("room_number")
if roomNumber == nil or roomNumber == "" then
    ctx.json(400, {msg = "房间号必填"})
    return
end

local roomTypeId = tonumber(arg("room_type_id")) or 0
local typeRes = state.orm().table({"room_types"}).where({store_id = sid, id = roomTypeId}).count({}).exec("base")
if typeRes.err ~= nil or typeRes.res.count == 0 then
    ctx.json(400, {msg = "所选房型不存在"})
    return
end

-- 唯一性预检：门店内查重（组合唯一索引兜底）
local dup = state.orm().table({"rooms"}).where({store_id = sid, room_number = roomNumber}).find({}).exec("base")
if dup.err ~= nil then
    ctx.json(400, {msg = "房间查询失败"})
    return
end
if next(dup.res) ~= nil then
    ctx.json(400, {msg = "房间号 " .. roomNumber .. " 已存在"})
    return
end

-- beds 从原始 body 读取（嵌套对象数组）
local bedsIn = common.body().beds
-- 兼容 beds 以 JSON 字符串传入（部分客户端/测试框架无法序列化嵌套 map）
if type(bedsIn) == "string" and bedsIn ~= "" then
    local ok, d = pcall(json.decode, bedsIn)
    if ok then bedsIn = d end
end

local bedsJson = nil
if type(bedsIn) == "table" and next(bedsIn) ~= nil then
    local seen = {}
    local norm = {}
    for _, b in ipairs(bedsIn) do
        local bname = tostring(b and b.name or "")
        if bname == "" then
            ctx.json(400, {msg = "床位名不能为空"})
            return
        end
        if seen[bname] then
            ctx.json(400, {msg = "床位名称重复"})
            return
        end
        seen[bname] = true
        norm[#norm + 1] = {name = bname, price = tonumber(b and b.price or 0) or 0}
    end
    bedsJson = norm
end

local res = state.orm()
    .table({"rooms"})
    .create({{
        store_id = sid,
        room_number = roomNumber,
        floor = tonumber(arg("floor")) or 1,
        room_type_id = roomTypeId,
        base_status = arg("base_status") or "clean",
        beds = bedsJson
    }})
    .exec("base")

-- create 返回行形状不稳定（含 beds 等表字段时返回非数组），统一按房号回读
if res.err ~= nil then
    ctx.json(400, {msg = "房间创建失败"})
    return
end
local fresh = state.orm().table({"rooms"}).where({store_id = sid, room_number = roomNumber}).find({}).exec("base")
if fresh.err ~= nil or next(fresh.res) == nil then
    ctx.json(400, {msg = "房间创建失败"})
    return
end

local room = fresh.res[1]
if room.beds ~= nil and room.beds ~= "" then
    local ok, arr = pcall(json.decode, room.beds)
    room.beds = (ok and type(arr) == "table" and next(arr) ~= nil) and arr or nil
else
    room.beds = nil
end
ctx.json(200, {msg = "房间创建成功", data = room})

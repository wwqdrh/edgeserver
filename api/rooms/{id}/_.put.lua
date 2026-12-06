-- 功能：PUT /api/rooms/{id} 修改房间（部分更新；beds 传 []/null 转标准房；门店内房号唯一校验）
-- middlewares=jwt;tenant;audit
-- request=[
--   {"name": "json@room_number", "type": "string"},
--   {"name": "json@floor", "type": "int"},
--   {"name": "json@room_type_id", "type": "int"},
--   {"name": "json@base_status", "type": "string"},
--   {"name": "json@beds", "type": "[]string"}
-- ]
-- description=更新本门店房间字段；beds 传 [] 或 null 表示转为标准房
-- tags=room

local common = require("common").bind(ctx, json)
local arg = common.arg
local sid = common.store()
if sid == nil then return end
sid = tonumber(sid)

local id = tonumber(arg("id"))
local row = state.orm().table({"rooms"}).where({store_id = sid, id = id}).find({}).exec("base")
if row.err ~= nil or next(row.res) == nil then
    ctx.json(400, {msg = "房间不存在"})
    return
end

local patch = {}
if (arg("room_number") ~= nil) then
    local roomNumber = arg("room_number")
    if roomNumber == nil or roomNumber == "" then
        ctx.json(400, {msg = "房间号不能为空"})
        return
    end
    local dup = state.orm().table({"rooms"}).where({store_id = sid, room_number = roomNumber}).find({}).exec("base")
    if dup.err ~= nil then
        ctx.json(400, {msg = "房间查询失败"})
        return
    end
    if next(dup.res) ~= nil and tonumber(dup.res[1].id) ~= id then
        ctx.json(400, {msg = "房间号 " .. roomNumber .. " 已存在"})
        return
    end
    patch.room_number = roomNumber
end
if (arg("floor") ~= nil) then patch.floor = tonumber(arg("floor")) or 1 end
if (arg("room_type_id") ~= nil) then
    local roomTypeId = tonumber(arg("room_type_id")) or 0
    local typeRes = state.orm().table({"room_types"}).where({store_id = sid, id = roomTypeId}).count({}).exec("base")
    if typeRes.err ~= nil or typeRes.res.count == 0 then
        ctx.json(400, {msg = "所选房型不存在"})
        return
    end
    patch.room_type_id = roomTypeId
end
if (arg("base_status") ~= nil) then patch.base_status = arg("base_status") end

-- beds 从原始 body 读取：键存在即认为要更新（[]/null → 标准房）
local body = common.body()
if type(body) == "table" and body.beds ~= nil then
    local bedsIn = body.beds
    -- 兼容 beds 以 JSON 字符串传入（部分客户端/测试框架无法序列化嵌套 map）
    if type(bedsIn) == "string" and bedsIn ~= "" then
        local ok, d = pcall(json.decode, bedsIn)
        if ok then bedsIn = d end
    end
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
            local nb = {name = bname, price = tonumber(b and b.price or 0) or 0}
            -- 床位保洁状态透传（beds JSON status 字段：'dirty'=待保洁，完成保洁由调用方去掉该键）
            local bst = tostring(b and b.status or "")
            if bst ~= "" then nb.status = bst end
            norm[#norm + 1] = nb
        end
        patch.beds = norm
    else
        patch.beds = "[[NIL]]"
    end
end

if next(patch) == nil then
    ctx.json(200, {msg = "未修改任何字段", data = row.res[1]})
    return
end
patch.updated_at = os.date("%Y-%m-%d %H:%M:%S")

local res = state.orm()
    .table({"rooms"})
    .where({store_id = sid, id = id})
    .update({patch})
    .exec("base")

if res.err ~= nil and res.err ~= "未更新任何记录" then
    ctx.json(400, {msg = "房间更新失败"})
    return
end

local fresh = state.orm().table({"rooms"}).where({store_id = sid, id = id}).find({}).exec("base")
local room = fresh.res[1]
if room.beds ~= nil and room.beds ~= "" then
    local ok, arr = pcall(json.decode, room.beds)
    room.beds = (ok and type(arr) == "table" and next(arr) ~= nil) and arr or nil
else
    room.beds = nil
end
ctx.json(200, {msg = "房间更新成功", data = room})

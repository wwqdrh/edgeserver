-- 功能：GET /api/orders 本门店订单列表（status/room_id 精确过滤 + keyword 模糊匹配单号/客人/手机号/床位）
-- middlewares=jwt;tenant;audit
-- request=[
--   {"name": "query@status", "type": "string"},
--   {"name": "query@room_id", "type": "int"},
--   {"name": "query@keyword", "type": "string"}
-- ]
-- description=本门店订单列表查询，过滤条件均可选，按 id 升序
-- tags=order

local common = require("common").bind(ctx, json)
local arg = common.arg
local sid = common.store()
if sid == nil then return end
sid = tonumber(sid)

-- 惰性自动流转：按门店入住/退房时间推进到点订单（幂等，失败不阻断查询）
local autostatus = require("autostatus")
autostatus.run(sid, nil, nil, json)

-- store_id 恒为过滤条件（数据隔离核心）
local conds = {"store_id = ?"}
local params = {sid}

local status = arg("status")
if status ~= nil and status ~= "" then
    conds[#conds + 1] = "status = ?"
    params[#params + 1] = status
end

local roomId = arg("room_id")
if roomId ~= nil and roomId ~= "" then
    conds[#conds + 1] = "room_id = ?"
    params[#params + 1] = tonumber(roomId) or roomId
end

local kw = arg("keyword")
if kw ~= nil and kw ~= "" then
    conds[#conds + 1] = "(order_no LIKE ? OR guest_name LIKE ? OR phone LIKE ? OR bed_name LIKE ?)"
    local like = "%" .. kw .. "%"
    params[#params + 1] = like
    params[#params + 1] = like
    params[#params + 1] = like
    params[#params + 1] = like
end

local arr = {table.concat(conds, " AND ")}
for _, p in ipairs(params) do arr[#arr + 1] = p end

local res = state.orm().table({"orders"}).where(arr).order("id ASC").find({}).exec("base")
if res.err ~= nil then
    ctx.json(400, {msg = "订单列表查询失败", detail = tostring(res.err)})
    return
end
ctx.json(200, {msg = "查询成功", data = res.res or {}})

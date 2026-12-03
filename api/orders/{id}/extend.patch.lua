-- 功能：PATCH /api/orders/{id}/extend 续住（新退房日须晚于原退房日，本门店内延长区间无冲突）
-- middlewares=jwt;tenant;audit
-- request=[
--   {"name": "json@check_out_date", "type": "string", "required": true}
-- ]
-- description=续住延长退房日；校验新退房日 > 原退房日，且 [原退房日, 新退房日) 区间内同单元本门店无冲突订单
-- tags=order

local common = require("common").bind(ctx, json)
local arg = common.arg
local sid = common.store()
if sid == nil then return end
sid = tonumber(sid)

local id = tonumber(arg("id"))
local newCo = arg("check_out_date")
if newCo == nil or newCo == "" then
    ctx.json(400, {msg = "新的退房日期必填"})
    return
end

local row = state.orm().table({"orders"}).where({store_id = sid, id = id}).find({}).exec("base")
if row.err ~= nil or next(row.res) == nil then
    ctx.json(400, {msg = "订单不存在"})
    return
end
local order = row.res[1]
local oldCo = order.check_out_date

local function tots(s)
    local y, m, d = string.match(s or "", "^(%d+)-(%d+)-(%d+)$")
    if not y then return nil end
    return os.time({year = tonumber(y), month = tonumber(m), day = tonumber(d), hour = 12})
end
local a, b = tots(oldCo), tots(newCo)
if a == nil or b == nil then
    ctx.json(400, {msg = "日期格式需为 YYYY-MM-DD"})
    return
end
if b <= a then
    ctx.json(400, {msg = "新的退房日期需晚于原退房日期"})
    return
end

-- 延长区间 [原退房日, 新退房日) 冲突校验（本门店）：床位单只冲突同床，整房单冲突整个房间（排除本单）
local confSql
local confArgs
if order.unit == "bed" then
    confSql = "store_id = ? AND room_id = ? AND id != ? AND status IN ('booked', 'checked_in') AND check_in_date < ? AND check_out_date > ? AND (unit = 'room' OR (unit = 'bed' AND bed_name = ?))"
    confArgs = {sid, order.room_id, id, newCo, oldCo, order.bed_name}
else
    confSql = "store_id = ? AND room_id = ? AND id != ? AND status IN ('booked', 'checked_in') AND check_in_date < ? AND check_out_date > ?"
    confArgs = {sid, order.room_id, id, newCo, oldCo}
end
local conf = state.orm().table({"orders"}).where({confSql, unpack(confArgs)}).count({}).exec("base")
if conf.err ~= nil then
    ctx.json(400, {msg = "续住冲突检测失败"})
    return
end
if conf.res.count > 0 then
    if order.unit == "bed" then
        ctx.json(400, {msg = "床位 " .. (order.bed_name or "") .. " 在该时段已被预订"})
    else
        ctx.json(400, {msg = "该房间在所选时段已被预订"})
    end
    return
end

local res = state.orm()
    .table({"orders"})
    .where({"store_id = ? AND id = ?", sid, id})
    .update({{check_out_date = newCo, updated_at = os.date("%Y-%m-%d %H:%M:%S")}})
    .exec("base")

if res.err ~= nil and res.err ~= "未更新任何记录" then
    ctx.json(400, {msg = "续住失败"})
    return
end

local fresh = state.orm().table({"orders"}).where({store_id = sid, id = id}).find({}).exec("base")
ctx.json(200, {msg = "续住成功", data = fresh.res[1]})

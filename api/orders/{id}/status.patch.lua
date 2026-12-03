-- 功能：PATCH /api/orders/{id}/status 本门店订单状态变更（退房联动房间置脏、取消联动房间释放，均需无其他活跃订单）
-- middlewares=jwt;tenant;audit
-- request=[
--   {"name": "json@status", "type": "string", "required": true, "validate": "oneof=booked checked_in checked_out cancelled"}
-- ]
-- description=变更订单状态：→checked_out 且房间无其他活跃订单时置 dirty；→cancelled 且无其他活跃订单时置 clean
-- tags=order

local common = require("common").bind(ctx, json)
local arg = common.arg
local sid = common.store()
if sid == nil then return end
sid = tonumber(sid)

local id = tonumber(arg("id"))
if id == nil then
    ctx.json(400, {msg = "无效的订单ID"})
    return
end
local target = arg("status")
local valid = {booked = true, checked_in = true, checked_out = true, cancelled = true}
if target == nil or not valid[target] then
    ctx.json(400, {msg = "无效的订单状态"})
    return
end

local row = state.orm().table({"orders"}).where({store_id = sid, id = id}).find({}).exec("base")
if row.err ~= nil or next(row.res) == nil then
    ctx.json(400, {msg = "订单不存在"})
    return
end
local order = row.res[1]
local old = order.status

-- 房间状态联动判定（先于事务计算好，事务内只做写入；活跃订单计数限本门店）
local roomStatus = nil
if target == "checked_out" and old ~= "checked_out" then
    local others = state.orm()
        .table({"orders"})
        .where({"store_id = ? AND room_id = ? AND id != ? AND status IN ('booked', 'checked_in')", sid, order.room_id, id})
        .count({})
        .exec("base")
    if others.err == nil and others.res.count == 0 then
        roomStatus = "dirty"
    end
elseif target == "cancelled" and old ~= "cancelled" then
    local others = state.orm()
        .table({"orders"})
        .where({"store_id = ? AND room_id = ? AND id != ? AND status IN ('booked', 'checked_in')", sid, order.room_id, id})
        .count({})
        .exec("base")
    if others.err == nil and others.res.count == 0 then
        roomStatus = "clean"
    end
end

local now = os.date("%Y-%m-%d %H:%M:%S")
local steps = {
    state.orm().table({"orders"}).where({"store_id = ? AND id = ?", sid, id}).update({{status = target, updated_at = now}}).data
}
if roomStatus ~= nil then
    steps[#steps + 1] = state.orm().table({"rooms"}).where({"store_id = ? AND id = ?", sid, order.room_id}).update({{base_status = roomStatus, updated_at = now}}).data
end

local tx = state.orm().transaction(steps).exec("base")
if tx.err ~= nil then
    ctx.json(400, {msg = "订单状态更新失败"})
    return
end

local fresh = state.orm().table({"orders"}).where({store_id = sid, id = id}).find({}).exec("base")
if fresh.err ~= nil or next(fresh.res) == nil then
    ctx.json(200, {msg = "订单状态更新成功"})
    return
end
ctx.json(200, {msg = "订单状态更新成功", data = fresh.res[1] or fresh.res})

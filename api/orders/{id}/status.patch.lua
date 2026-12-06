-- 功能：PATCH /api/orders/{id}/status 本门店订单状态变更（退房联动房间置脏、取消联动房间释放，均需无其他活跃订单）
-- middlewares=jwt;tenant;audit
-- request=[
--   {"name": "json@status", "type": "string", "required": true, "validate": "oneof=booked checked_in checked_out cancelled"}
-- ]
-- description=变更订单状态：→checked_out 床位单仅标记该床位 dirty（beds JSON status 字段），整房单无其他活跃订单时房间置 dirty；→cancelled 且无其他活跃订单时整房置 clean（床位单不动房态）
-- tags=order

local common = require("common").bind(ctx, json)
local bedstatus = require("bedstatus")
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

local now = os.date("%Y-%m-%d %H:%M:%S")

-- 房间/床位状态联动判定（先于事务计算好，事务内只做写入；活跃订单计数限本门店）
-- 床位单按床位粒度标脏（退一张床只脏一张床）；整房单保持房间级联动
local roomStatus = nil
local bedStep = nil
if target == "checked_out" and old ~= "checked_out" then
    if order.unit == "bed" and order.bed_name ~= nil and order.bed_name ~= "" then
        bedStep = bedstatus.bedStep(sid, order.room_id, order.bed_name, true, now, json)
    else
        local others = state.orm()
            .table({"orders"})
            .where({"store_id = ? AND room_id = ? AND id != ? AND status IN ('booked', 'checked_in')", sid, order.room_id, id})
            .count({})
            .exec("base")
        if others.err == nil and others.res.count == 0 then
            roomStatus = "dirty"
        end
    end
elseif target == "cancelled" and old ~= "cancelled" then
    -- 床位单取消：客人未实际使用床位，无保洁联动
    if order.unit ~= "bed" then
        local others = state.orm()
            .table({"orders"})
            .where({"store_id = ? AND room_id = ? AND id != ? AND status IN ('booked', 'checked_in')", sid, order.room_id, id})
            .count({})
            .exec("base")
        if others.err == nil and others.res.count == 0 then
            roomStatus = "clean"
        end
    end
end

local steps = {
    state.orm().table({"orders"}).where({"store_id = ? AND id = ?", sid, id}).update({{status = target, updated_at = now}}).data
}
if bedStep ~= nil then
    steps[#steps + 1] = bedStep
end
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

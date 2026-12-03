-- 功能：POST /api/orders/{id}/change-room 本门店换房/换床编排（事务：目标冲突校验→原房间联动→改单→差价退款）
-- middlewares=jwt;tenant;audit
-- request=[
--   {"name": "json@room_id", "type": "int", "required": true},
--   {"name": "json@room_type_name", "type": "string"},
--   {"name": "json@check_out_date", "type": "string", "required": true},
--   {"name": "json@total_diff", "type": "number"},
--   {"name": "json@bed_name", "type": "string"}
-- ]
-- description=换房编排：床位单校验目标床位冲突；整房单换房才校验目标房间冲突；room_id 变化时联动原房间（床位单无其他活跃单置 dirty、整房单置 clean，同房换床不动房态）；total_diff<0 创建 type=diff 差价退款；目标房间须属于本门店
-- tags=order

local common = require("common").bind(ctx, json)
local arg = common.arg
local sid = common.store()
if sid == nil then return end
sid = tonumber(sid)

local id = tonumber(arg("id"))
local newRoomId = tonumber(arg("room_id"))
local newCo = arg("check_out_date")
local totalDiff = tonumber(arg("total_diff")) or 0
if newRoomId == nil or newCo == nil or newCo == "" then
    ctx.json(400, {msg = "目标房间与新的退房日期必填"})
    return
end

local row = state.orm().table({"orders"}).where({store_id = sid, id = id}).find({}).exec("base")
if row.err ~= nil or next(row.res) == nil then
    ctx.json(400, {msg = "原订单不存在"})
    return
end
local order = row.res[1]
local isBed = order.unit == "bed"
local newBedName = arg("bed_name")

-- 目标房间必须属于本门店（防跨店换房）
if newRoomId ~= tonumber(order.room_id) then
    local roomRes = state.orm().table({"rooms"}).where({store_id = sid, id = newRoomId}).count({}).exec("base")
    if roomRes.err ~= nil or roomRes.res.count == 0 then
        ctx.json(400, {msg = "目标房间不存在"})
        return
    end
end

-- 目标单元冲突校验（本门店，排除本单）：床位单校验同床；整房单换到不同房间才校验
if isBed then
    if newBedName == nil or newBedName == "" then
        ctx.json(400, {msg = "床位订单换房需指定目标床位"})
        return
    end
    local conf = state.orm()
        .table({"orders"})
        .where({"store_id = ? AND room_id = ? AND id != ? AND status IN ('booked', 'checked_in') AND check_in_date < ? AND check_out_date > ? AND (unit = 'room' OR (unit = 'bed' AND bed_name = ?))", sid, newRoomId, id, newCo, order.check_in_date, newBedName})
        .count({})
        .exec("base")
    if conf.err ~= nil then
        ctx.json(400, {msg = "换房冲突检测失败"})
        return
    end
    if conf.res.count > 0 then
        ctx.json(400, {msg = "床位 " .. newBedName .. " 在该时段已被预订"})
        return
    end
elseif newRoomId ~= tonumber(order.room_id) then
    local conf = state.orm()
        .table({"orders"})
        .where({"store_id = ? AND room_id = ? AND id != ? AND status IN ('booked', 'checked_in') AND check_in_date < ? AND check_out_date > ?", sid, newRoomId, id, newCo, order.check_in_date})
        .count({})
        .exec("base")
    if conf.err ~= nil then
        ctx.json(400, {msg = "换房冲突检测失败"})
        return
    end
    if conf.res.count > 0 then
        ctx.json(400, {msg = "目标房间在所选时段已被预订"})
        return
    end
end

-- 原房间联动（仅真正换走时）：床位单无其他活跃单置 dirty；整房单置 clean（活跃计数限本门店）
local oldRoomStatus = nil
if newRoomId ~= tonumber(order.room_id) then
    if isBed then
        local others = state.orm()
            .table({"orders"})
            .where({"store_id = ? AND room_id = ? AND id != ? AND status IN ('booked', 'checked_in')", sid, order.room_id, id})
            .count({})
            .exec("base")
        if others.err == nil and others.res.count == 0 then
            oldRoomStatus = "dirty"
        end
    else
        oldRoomStatus = "clean"
    end
end

-- 差价退款记录（total_diff < 0 时）：refund_no = 门店内 RF{当天}{3位序号}
local refundRec = nil
local now = os.date("%Y-%m-%d %H:%M:%S")
local today = os.date("%Y%m%d")
local steps = {}

local orderPatch = {room_id = newRoomId, check_out_date = newCo, updated_at = now}
if isBed then orderPatch.bed_name = newBedName end
steps[#steps + 1] = state.orm().table({"orders"}).where({"store_id = ? AND id = ?", sid, id}).update({orderPatch}).data

if oldRoomStatus ~= nil then
    steps[#steps + 1] = state.orm().table({"rooms"}).where({"store_id = ? AND id = ?", sid, order.room_id}).update({{base_status = oldRoomStatus, updated_at = now}}).data
end

local function nights(ci, co)
    local function tots(s)
        local y, m, d = string.match(s or "", "^(%d+)-(%d+)-(%d+)$")
        if not y then return 0 end
        return os.time({year = tonumber(y), month = tonumber(m), day = tonumber(d), hour = 12})
    end
    return math.floor((tots(co) - tots(ci)) / 86400 + 0.5)
end

if totalDiff < 0 then
    local refundNo = nil
    for attempt = 1, 10 do
        local cnt = state.orm().table({"refunds"}).where({store_id = sid}).count({}).exec("base")
        local seq = ((cnt.err == nil) and (cnt.res.count or 0) or 0) + attempt
        local candidate = "RF" .. today .. string.format("%03d", seq)
        local probe = state.orm().table({"refunds"}).where({store_id = sid, refund_no = candidate}).find({}).exec("base")
        if probe.err == nil and next(probe.res) == nil then
            refundNo = candidate
            break
        end
    end
    if refundNo == nil then
        ctx.json(400, {msg = "退款单号生成失败"})
        return
    end
    local refundAmount = math.abs(totalDiff)
    local roomTypeName = arg("room_type_name") or ""
    refundRec = {
        store_id = sid,
        refund_no = refundNo,
        order_id = id,
        room_id = newRoomId,
        unit = order.unit or "room",
        bed_name = isBed and newBedName or nil,
        type = "diff",
        refund_amount = refundAmount,
        original_amount = tonumber(order.amount) or 0,
        check_out_date = newCo,
        original_nights = nights(order.check_in_date, newCo),
        actual_check_out_date = nil,
        actual_nights = nil,
        reason = string.format("换房降级：%s换至%s，退差价¥%.2f", order.order_no, roomTypeName, refundAmount),
        created_at = now
    }
    steps[#steps + 1] = state.orm().table({"refunds"}).create({refundRec}).data
end

local tx = state.orm().transaction(steps).exec("base")
if tx.err ~= nil then
    ctx.json(400, {msg = "换房失败"})
    return
end

-- 回填退款记录 id 并取最新订单
if refundRec ~= nil and tx.res ~= nil then
    local key = "res" .. #steps
    local created = tx.res[key]
    if type(created) == "table" and created[1] ~= nil and created[1].id ~= nil then
        refundRec.id = created[1].id
    end
end
local fresh = state.orm().table({"orders"}).where({store_id = sid, id = id}).find({}).exec("base")
ctx.json(200, {msg = "换房成功", data = {order = fresh.res[1], refund = refundRec}})

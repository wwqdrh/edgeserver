-- 功能：POST /api/orders/{id}/refund 本门店部分退款（提前退房：校验日期→改单→房间置脏→type=partial 退款记录，事务）
-- middlewares=jwt;tenant;audit
-- request=[
--   {"name": "json@actual_check_out_date", "type": "string", "required": true},
--   {"name": "json@reason", "type": "string"}
-- ]
-- description=提前退房部分退款：actual 须早于原退房日且不早于入住日；refund_amount=round(amount*(1-actual/original)*100)/100；退款记录 check_out_date/original_nights 记录修改前的原值
-- tags=order

local common = require("common").bind(ctx, json)
local bedstatus = require("bedstatus")
local arg = common.arg
local sid = common.store()
if sid == nil then return end
sid = tonumber(sid)

local id = tonumber(arg("id"))
local actual = arg("actual_check_out_date")
if actual == nil or actual == "" then
    ctx.json(400, {msg = "实际退房日期必填"})
    return
end

local row = state.orm().table({"orders"}).where({store_id = sid, id = id}).find({}).exec("base")
if row.err ~= nil or next(row.res) == nil then
    ctx.json(400, {msg = "订单不存在"})
    return
end
local order = row.res[1]

local function tots(s)
    local y, m, d = string.match(s or "", "^(%d+)-(%d+)-(%d+)$")
    if not y then return nil end
    return os.time({year = tonumber(y), month = tonumber(m), day = tonumber(d), hour = 12})
end
local tActual, tCo, tCi = tots(actual), tots(order.check_out_date), tots(order.check_in_date)
if tActual == nil or tCo == nil or tCi == nil then
    ctx.json(400, {msg = "日期格式需为 YYYY-MM-DD"})
    return
end
if tActual >= tCo then
    ctx.json(400, {msg = "实际退房日期需早于原退房日期（如需全额退房请使用取消订单）"})
    return
end
if tActual < tCi then
    ctx.json(400, {msg = "实际退房日期不能早于入住日期"})
    return
end

local function nightsOf(a, b) return math.floor((b - a) / 86400 + 0.5) end
local function round2(x) return math.floor(x * 100 + 0.5) / 100 end

-- 原口径必须在修改订单前捕获（check_out_date 即将被缩短）
local originalNights = nightsOf(tCi, tCo)
local actualNights = nightsOf(tCi, tActual)
local amount = tonumber(order.amount) or 0
local refundAmount = 0
if originalNights > 0 and amount > 0 then
    refundAmount = round2(amount * (1 - actualNights / originalNights))
end

-- 房间/床位置脏判定（本门店）：床位单仅标记该床位 dirty；整房单无其他活跃订单时房间置脏
local roomStatus = nil
local bedStep = nil
local now = os.date("%Y-%m-%d %H:%M:%S")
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
local today = os.date("%Y%m%d")

-- refund_no 门店内生成；UNIQUE(store_id, refund_no) 兜底重试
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

local reason = arg("reason")
if reason == nil or reason == "" then reason = "提前退房部分退款" end

local refundRec = {
    store_id = sid,
    refund_no = refundNo,
    order_id = id,
    room_id = tonumber(order.room_id),
    unit = order.unit or "room",
    bed_name = order.bed_name,
    type = "partial",
    refund_amount = refundAmount,
    original_amount = amount,
    check_out_date = order.check_out_date,
    original_nights = originalNights,
    actual_check_out_date = actual,
    actual_nights = actualNights,
    reason = reason,
    created_at = now
}

local steps = {
    state.orm().table({"orders"}).where({"store_id = ? AND id = ?", sid, id}).update({{check_out_date = actual, status = "checked_out", updated_at = now}}).data
}
if bedStep ~= nil then
    steps[#steps + 1] = bedStep
end
if roomStatus ~= nil then
    steps[#steps + 1] = state.orm().table({"rooms"}).where({"store_id = ? AND id = ?", sid, order.room_id}).update({{base_status = roomStatus, updated_at = now}}).data
end
steps[#steps + 1] = state.orm().table({"refunds"}).create({refundRec}).data

local tx = state.orm().transaction(steps).exec("base")
if tx.err ~= nil then
    ctx.json(400, {msg = "部分退款失败"})
    return
end

local created = tx.res["res" .. #steps]
if type(created) == "table" and created[1] ~= nil and created[1].id ~= nil then
    refundRec.id = created[1].id
end
local fresh = state.orm().table({"orders"}).where({store_id = sid, id = id}).find({}).exec("base")
ctx.json(200, {msg = "部分退款成功", data = {order = fresh.res[1], refund = refundRec}})

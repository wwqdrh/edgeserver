-- 功能：POST /api/orders/{id}/cancel 取消本门店订单（status→cancelled + type=full 全额退款 + 房间释放，事务；幂等校验）
-- middlewares=jwt;tenant;audit
-- request=[
--   {"name": "json@reason", "type": "string"}
-- ]
-- description=取消订单：全额退款记录（refund_amount=amount，reason 入参或默认「取消订单」），无其他活跃订单时房间置 clean；已取消订单返回 400
-- tags=order

local common = require("common").bind(ctx, json)
local arg = common.arg
local sid = common.store()
if sid == nil then return end
sid = tonumber(sid)

local id = tonumber(arg("id"))
local row = state.orm().table({"orders"}).where({store_id = sid, id = id}).find({}).exec("base")
if row.err ~= nil or next(row.res) == nil then
    ctx.json(400, {msg = "订单不存在"})
    return
end
local order = row.res[1]
if order.status == "cancelled" then
    ctx.json(400, {msg = "订单已取消"})
    return
end

-- 房间释放判定（本门店）：无其他活跃订单时置 clean
-- 床位单取消：客人未实际使用床位，无保洁联动，不动房间状态
local roomStatus = nil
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

local function nights(ci, co)
    local function tots(s)
        local y, m, d = string.match(s or "", "^(%d+)-(%d+)-(%d+)$")
        if not y then return 0 end
        return os.time({year = tonumber(y), month = tonumber(m), day = tonumber(d), hour = 12})
    end
    return math.floor((tots(co) - tots(ci)) / 86400 + 0.5)
end

local now = os.date("%Y-%m-%d %H:%M:%S")
local today = os.date("%Y%m%d")

-- refund_no 门店内生成：RF{当天}{3位序号}，序号 = 本门店已有退款数 + 1；UNIQUE(store_id, refund_no) 兜底重试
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

local amount = tonumber(order.amount) or 0
local reason = arg("reason")
if reason == nil or reason == "" then reason = "取消订单" end

local refundRec = {
    store_id = sid,
    refund_no = refundNo,
    order_id = id,
    room_id = tonumber(order.room_id),
    unit = order.unit or "room",
    bed_name = order.bed_name,
    type = "full",
    refund_amount = amount,
    original_amount = amount,
    check_out_date = order.check_out_date,
    original_nights = nights(order.check_in_date, order.check_out_date),
    actual_check_out_date = nil,
    actual_nights = nil,
    reason = reason,
    created_at = now
}

local steps = {
    state.orm().table({"orders"}).where({"store_id = ? AND id = ?", sid, id}).update({{status = "cancelled", updated_at = now}}).data
}
if roomStatus ~= nil then
    steps[#steps + 1] = state.orm().table({"rooms"}).where({"store_id = ? AND id = ?", sid, order.room_id}).update({{base_status = roomStatus, updated_at = now}}).data
end
steps[#steps + 1] = state.orm().table({"refunds"}).create({refundRec}).data

local tx = state.orm().transaction(steps).exec("base")
if tx.err ~= nil then
    ctx.json(400, {msg = "取消订单失败"})
    return
end

local created = tx.res["res" .. #steps]
if type(created) == "table" and created[1] ~= nil and created[1].id ~= nil then
    refundRec.id = created[1].id
end
local fresh = state.orm().table({"orders"}).where({store_id = sid, id = id}).find({}).exec("base")
ctx.json(200, {msg = "订单已取消", data = {order = fresh.res[1], refund = refundRec}})

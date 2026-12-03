-- 功能：POST /api/orders 创建订单（unit 推断 + 本门店时段冲突校验 + 门店内 order_no 生成 HT{入住日}{序号}）
-- middlewares=jwt;tenant;audit
-- request=[
--   {"name": "json@room_id", "type": "int", "required": true},
--   {"name": "json@guest_name", "type": "string", "required": true},
--   {"name": "json@phone", "type": "string"},
--   {"name": "json@check_in_date", "type": "string", "required": true},
--   {"name": "json@check_out_date", "type": "string", "required": true},
--   {"name": "json@unit", "type": "string"},
--   {"name": "json@bed_name", "type": "string"},
--   {"name": "json@source", "type": "string"},
--   {"name": "json@amount", "type": "number"},
--   {"name": "json@deposit", "type": "number"},
--   {"name": "json@remark", "type": "string"}
-- ]
-- description=创建订单；unit 缺省时按 bed_name 推断（床位单冲突同床，整房单冲突整个房间）；房间须属于本门店
-- tags=order

local common = require("common").bind(ctx, json)
local arg = common.arg
local sid = common.store()
if sid == nil then return end
sid = tonumber(sid)

local body = common.body()

local roomId = tonumber(body.room_id or arg("room_id"))
local guestName = body.guest_name or arg("guest_name")
local checkIn = body.check_in_date or arg("check_in_date")
local checkOut = body.check_out_date or arg("check_out_date")
if roomId == nil or guestName == nil or guestName == "" or checkIn == nil or checkIn == "" or checkOut == nil or checkOut == "" then
    ctx.json(400, {msg = "订单信息不完整（房间/客人/入住退房日期必填）"})
    return
end

-- 房间必须属于本门店（防跨店挂单）
local roomRes = state.orm().table({"rooms"}).where({store_id = sid, id = roomId}).find({}).exec("base")
if roomRes.err ~= nil or next(roomRes.res) == nil then
    ctx.json(400, {msg = "房间不存在"})
    return
end

-- unit 推断：显式传 unit 优先；否则有 bed_name 视为床位订单
local unit = body.unit or arg("unit")
if unit == nil or unit == "" then
    local bn = body.bed_name or arg("bed_name")
    unit = (bn ~= nil and bn ~= "") and "bed" or "room"
end
local bedName = unit == "bed" and (body.bed_name or arg("bed_name")) or nil

-- 冲突校验（本门店内，已取消订单不参与）：床位单只与同床冲突；整房单与该房间任何活跃订单冲突
local confSql
local confArgs
if unit == "bed" then
    confSql = "store_id = ? AND room_id = ? AND status IN ('booked', 'checked_in') AND check_in_date < ? AND check_out_date > ? AND (unit = 'room' OR (unit = 'bed' AND bed_name = ?))"
    confArgs = {sid, roomId, checkOut, checkIn, bedName}
else
    confSql = "store_id = ? AND room_id = ? AND status IN ('booked', 'checked_in') AND check_in_date < ? AND check_out_date > ?"
    confArgs = {sid, roomId, checkOut, checkIn}
end
local conf = state.orm().table({"orders"}).where({confSql, unpack(confArgs)}).count({}).exec("base")
if conf.err ~= nil then
    ctx.json(400, {msg = "订单冲突检测失败"})
    return
end
if conf.res.count > 0 then
    if unit == "bed" then
        ctx.json(400, {msg = "床位 " .. bedName .. " 在该时段已被预订"})
    else
        ctx.json(400, {msg = "该房间在所选时段已被预订"})
    end
    return
end

-- order_no：门店内 HT{入住日去掉-}{3位序号}，序号 = 本门店该入住日已有订单数 + 1；
-- UNIQUE(store_id, order_no) 兜底，号被占用时顺延重试
local dateStr = string.gsub(checkIn, "-", "")
local orderNo = nil
for attempt = 1, 10 do
    local dayCnt = state.orm().table({"orders"}).where({store_id = sid, check_in_date = checkIn}).count({}).exec("base")
    local seq = ((dayCnt.err == nil) and (dayCnt.res.count or 0) or 0) + attempt
    orderNo = "HT" .. dateStr .. string.format("%03d", seq)
    local probe = state.orm().table({"orders"}).where({store_id = sid, order_no = orderNo}).find({}).exec("base")
    if probe.err ~= nil then
        ctx.json(400, {msg = "订单号生成失败"})
        return
    end
    if next(probe.res) == nil then
        break
    end
    orderNo = nil
end
if orderNo == nil then
    ctx.json(400, {msg = "订单号生成失败，请重试"})
    return
end

local amount = tonumber(body.amount or arg("amount")) or 0
local deposit = tonumber(body.deposit or arg("deposit")) or 0
local source = body.source or arg("source")
if source == nil or source == "" then source = "walk_in" end

local res = state.orm()
    .table({"orders"})
    .create({{
        store_id = sid,
        order_no = orderNo,
        room_id = roomId,
        unit = unit,
        bed_name = bedName,
        guest_name = guestName,
        phone = body.phone or arg("phone") or "",
        check_in_date = checkIn,
        check_out_date = checkOut,
        status = "booked",
        source = source,
        amount = amount,
        deposit = deposit,
        remark = body.remark or arg("remark") or ""
    }})
    .exec("base")

-- create 返回行形状不稳定，统一按 order_no 回读
if res.err ~= nil then
    ctx.json(400, {msg = "订单创建失败"})
    return
end
local fresh = state.orm().table({"orders"}).where({store_id = sid, order_no = orderNo}).find({}).exec("base")
if fresh.err ~= nil or next(fresh.res) == nil then
    ctx.json(400, {msg = "订单创建失败"})
    return
end
ctx.json(200, {msg = "订单创建成功", data = fresh.res[1]})

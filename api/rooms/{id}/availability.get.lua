-- 功能：GET /api/rooms/{id}/availability 本门店房间可订明细（床位级占用 + 整房冲突订单，区间 [start,end)）
-- middlewares=jwt;tenant;audit
-- request=[
--   {"name": "query@start", "type": "string"},
--   {"name": "query@end", "type": "string"}
-- ]
-- description=查询本门店房间在时段内的可订状态：标准房 bookable；青旅房返回 freeBeds/occupiedBeds/conflictOrders
-- tags=room

local common = require("common").bind(ctx, json)
local arg = common.arg
local sid = common.store()
if sid == nil then return end
sid = tonumber(sid)

local id = tonumber(arg("id"))
local start = arg("start")
local endDate = arg("end")
if start == nil or start == "" or endDate == nil or endDate == "" then
    ctx.json(400, {msg = "start 和 end 参数必填"})
    return
end

local row = state.orm().table({"rooms"}).where({store_id = sid, id = id}).find({}).exec("base")
if row.err ~= nil or next(row.res) == nil then
    ctx.json(400, {msg = "房间不存在"})
    return
end
local room = row.res[1]

local confRes = state.orm()
    .table({"orders"})
    .where({"store_id = ? AND room_id = ? AND status IN ('booked', 'checked_in') AND check_in_date < ? AND check_out_date > ?", sid, id, endDate, start})
    .find({})
    .exec("base")
local conflicts = (confRes.err == nil) and (confRes.res or {}) or {}
table.sort(conflicts, function(a, b) return (a.id or 0) < (b.id or 0) end)

local beds = nil
if room.beds ~= nil and room.beds ~= "" then
    local ok, arr = pcall(json.decode, room.beds)
    if ok and type(arr) == "table" then beds = arr end
end

local freeBeds = {}
local occupiedBeds = {}
local bookable = false

if beds ~= nil and next(beds) ~= nil then
    for _, bed in ipairs(beds) do
        local hit = nil
        for _, o in ipairs(conflicts) do
            if o.unit ~= "bed" or o.bed_name == bed.name then
                hit = o
                break
            end
        end
        if hit ~= nil then
            occupiedBeds[#occupiedBeds + 1] = {
                bedName = bed.name,
                guestName = hit.guest_name or "",
                orderNo = hit.order_no or ""
            }
        else
            freeBeds[#freeBeds + 1] = bed.name
        end
    end
    bookable = (room.base_status ~= "repair") and (#freeBeds > 0)
else
    bookable = (room.base_status ~= "repair") and (#conflicts == 0)
end

room.beds = beds
ctx.json(200, {msg = "查询成功", data = {
    room = room,
    bookable = bookable,
    freeBeds = freeBeds,
    occupiedBeds = occupiedBeds,
    conflictOrders = conflicts
}})

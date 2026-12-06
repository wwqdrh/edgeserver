-- 功能：GET /api/analytics/dashboard 本门店看板统计（stats 双口径 + schedule 今日简报 + rooms 房态，复刻 analyticsRepository）
-- middlewares=jwt;tenant;audit
-- request=[]
-- description=本门店看板数据：todayCheckIn/todayCheckOut/beds(total,occupied,free,occupancyRate)/todayIncome/incomeRate + 今日预抵预离入住 + 房间占用明细
-- tags=analytics

local common = require("common").bind(ctx, json)
local sid = common.store()
if sid == nil then return end
sid = tonumber(sid)

-- 惰性自动流转：保证看板统计/今日安排基于流转后的最新状态
local autostatus = require("autostatus")
autostatus.run(sid, nil, nil, json)

local function round2(x) return math.floor((x or 0) * 100 + 0.5) / 100 end
local function roundi(x) return math.floor((x or 0) + 0.5) end
local function tots(s)
    local y, m, d = string.match(s or "", "^(%d+)-(%d+)-(%d+)$")
    if not y then return 0 end
    return os.time({year = tonumber(y), month = tonumber(m), day = tonumber(d), hour = 12})
end
local function nightsOf(a, b) return math.floor((b - a) / 86400 + 0.5) end

local today = os.date("%Y-%m-%d")

-- 全部数据限本门店（数据隔离核心）
local roomsRes = state.orm().table({"rooms"}).where({store_id = sid}).order("id ASC").find({}).exec("base")
local ordersRes = state.orm().table({"orders"}).where({store_id = sid}).find({}).exec("base")
local typesRes = state.orm().table({"room_types"}).where({store_id = sid}).order("id ASC").find({}).exec("base")
if roomsRes.err ~= nil or ordersRes.err ~= nil then
    ctx.json(400, {msg = "看板统计失败"})
    return
end
local rooms = roomsRes.res or {}
local orders = ordersRes.res or {}
local typeNameById = {}
for _, t in ipairs(typesRes.res or {}) do typeNameById[tonumber(t.id)] = t.name end

local function occupiesToday(o)
    return o.status == "checked_in" and o.check_in_date <= today and o.check_out_date > today
end

-- stats：整房口径今日在住房间数
local todayCheckIn = 0
for _, room in ipairs(rooms) do
    for _, o in ipairs(orders) do
        if tonumber(o.room_id) == tonumber(room.id) and occupiesToday(o) then
            todayCheckIn = todayCheckIn + 1
            break
        end
    end
end

local todayCheckOut = 0
for _, o in ipairs(orders) do
    if o.check_out_date == today and o.status == "checked_out" then
        todayCheckOut = todayCheckOut + 1
    end
end

-- 床位口径
local totalBeds, occupiedBeds = 0, 0
for _, room in ipairs(rooms) do
    if room.beds ~= nil and room.beds ~= "" then
        local ok, beds = pcall(json.decode, room.beds)
        if ok and type(beds) == "table" then
            for _, bed in ipairs(beds) do
                totalBeds = totalBeds + 1
                for _, o in ipairs(orders) do
                    if tonumber(o.room_id) == tonumber(room.id) and o.unit == "bed" and o.bed_name == bed.name and occupiesToday(o) then
                        occupiedBeds = occupiedBeds + 1
                        break
                    end
                end
            end
        end
    end
end

-- 今日房费：非取消订单且今日为入住晚，按 amount/晚数 分摊
local todayIncome = 0
for _, o in ipairs(orders) do
    if o.status ~= "cancelled" and o.check_in_date <= today and o.check_out_date > today then
        local n = nightsOf(tots(o.check_in_date), tots(o.check_out_date))
        if n > 0 then todayIncome = todayIncome + ((tonumber(o.amount) or 0) / n) end
    end
end

local occupiedRooms = 0
for _, room in ipairs(rooms) do
    for _, o in ipairs(orders) do
        if tonumber(o.room_id) == tonumber(room.id) and occupiesToday(o) then
            occupiedRooms = occupiedRooms + 1
            break
        end
    end
end
local incomeRate = #rooms > 0 and roundi(occupiedRooms / #rooms * 100) or 0

-- schedule：今日预抵 + 今日预离 + 今日入住
local schedule = {}
local function pushSchedule(o, pill, pillCls)
    local roomNumber = ""
    for _, room in ipairs(rooms) do
        if tonumber(room.id) == tonumber(o.room_id) then roomNumber = room.room_number break end
    end
    schedule[#schedule + 1] = {
        time = roomNumber,
        title = o.guest_name or "",
        note = o.phone or "",
        pill = pill,
        pillCls = pillCls,
        pillType = pillCls
    }
end
for _, o in ipairs(orders) do
    if o.status == "booked" and o.check_in_date == today then pushSchedule(o, "预抵", "due") end
end
for _, o in ipairs(orders) do
    if o.status == "checked_in" and o.check_out_date == today then pushSchedule(o, "预离", "leave") end
end
for _, o in ipairs(orders) do
    if o.status == "checked_in" and o.check_in_date == today then pushSchedule(o, "入住", "live") end
end

-- rooms：房态 + 在住客人摘要 + 当前订单
local roomList = {}
for _, room in ipairs(rooms) do
    local current = {}
    for _, o in ipairs(orders) do
        if tonumber(o.room_id) == tonumber(room.id) and occupiesToday(o) then
            current[#current + 1] = o
        end
    end
    local names = {}
    for _, o in ipairs(current) do names[#names + 1] = o.guest_name or "" end

    local bedsOut = nil
    if room.beds ~= nil and room.beds ~= "" then
        local ok, beds = pcall(json.decode, room.beds)
        if ok and type(beds) == "table" and next(beds) ~= nil then bedsOut = beds end
    end

    local status = room.base_status
    if #current > 0 then
        status = "live"
    elseif room.base_status == "repair" then
        status = "repair"
    end

    roomList[#roomList + 1] = {
        id = room.id,
        room_number = room.room_number,
        floor = tonumber(room.floor),
        room_type_id = room.room_type_id,
        room_type_name = typeNameById[tonumber(room.room_type_id)] or "",
        base_status = room.base_status,
        beds = bedsOut,
        status = status,
        guestSummary = table.concat(names, "、"),
        currentOrders = current
    }
end

ctx.json(200, {msg = "查询成功", data = {
    stats = {
        todayCheckIn = todayCheckIn,
        todayCheckOut = todayCheckOut,
        beds = {
            total = totalBeds,
            occupied = occupiedBeds,
            free = totalBeds - occupiedBeds,
            occupancyRate = totalBeds > 0 and roundi(occupiedBeds / totalBeds * 100) or 0
        },
        todayIncome = round2(todayIncome),
        incomeRate = incomeRate
    },
    schedule = schedule,
    rooms = roomList
}})

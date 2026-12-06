-- mtassign.lua — 美团订单自动分房共享逻辑（供 assign 接口与手工新增订单复用）
--
-- 职责：
--   1. 美团房型名清洗与本地房型匹配（去「+套餐追加段」「【标签】尾缀」后精确/前缀匹配）
--   2. 空闲单元推算：标准房整房占用 / 青旅房按床位占用，冲突口径与 POST /api/orders 一致
--      （活跃 = booked/checked_in，[check_in, check_out) 重叠即冲突，已取消单不参与）
--   3. 幂等落库：订单号约定 MT{ext_order_id}（多间 -2/-3…），已存在则同步状态/客人信息；
--      美团状态变更为已取消/已退款时联动取消占用并释放房间（无其他活跃单置 clean）
--
-- 防超卖核心：分配前逐候选单元做时段冲突校验，空间不足整单拒绝（不部分占用）。
--
-- 实现说明：本模块用 map 条件查询、冲突/关联判定在内存中过滤——这是为批量分房
--   做的一次性预取设计（assignMany 共享 cache，避免逐单重复读库）。
--   历史：edge ORM raw where 曾有跨查询状态泄漏（2026-12-06 前的旧 libstate.so），
--   当时 map 条件兼作规避手段；新版已修复（table() 重置指令），raw where 可放心使用。

local M = {}

local state = require("state")

local now = function()
    return os.date("%Y-%m-%d %H:%M:%S")
end

-- ==================== 名称与状态 ====================

-- 清洗美团房型显示名：去掉附加套餐段与尾缀标签
function M.cleanRoomName(name)
    local s = tostring(name or "")
    s = s:gsub("%s*%+.*$", "")          -- 「+Uboray・礼遇【…】」等追加段
    s = s:gsub("【[^】]*】", "")        -- 「【标准价】」等尾缀标签
    s = s:gsub("%s+$", "")
    return s
end

-- 主体名：再去掉「（…）」括号描述段与截断尾巴（…），用于与被截断存储的本地房型名匹配
-- 例：Sonic 清晖雅境大床房（植物造景丨新风系统）→ Sonic 清晖雅境大床房
function M.coreName(name)
    local s = M.cleanRoomName(name)
    s = s:gsub("（[^）]*）", "")        -- 全角括号描述段
    s = s:gsub("%([^%)]*%)", "")       -- 半角括号描述段
    s = s:gsub("%.%.%.+$", "")         -- 字面截断尾巴 ...
    s = s:gsub("…+$", "")              -- 省略号尾
    s = s:gsub("%s+$", "")
    return s
end

-- 美团订单状态 → 系统订单状态（未知状态按预订处理）
function M.mapStatus(mtStatus)
    local s = tostring(mtStatus or "")
    if s == "已入住" then return "checked_in" end
    if s == "已取消" or s == "已退款" then return "cancelled" end
    return "booked"                      -- 已接受/已确定/部分退款 等
end

-- 是否取消类状态（不占房量）
function M.isCancelledStatus(mtStatus)
    local s = tostring(mtStatus or "")
    return s == "已取消" or s == "已退款"
end

-- ==================== 房型匹配 ====================

-- 美团房型名 → 本地房型（room_types 行）
-- 匹配优先级：清洗名精确相等 > 主体名精确相等 > 前缀互为开头 > 主体名前缀互为开头
-- 主体名匹配兼容本地房型名被截断存储的场景（如「Sonic 清晖雅境大床房（植物造景...」）
function M.matchRoomType(roomName, roomTypes)
    local cleaned = M.cleanRoomName(roomName)
    if cleaned == "" then return nil end
    local core = M.coreName(roomName)
    for _, rt in ipairs(roomTypes) do
        if rt.name == cleaned then return rt end
    end
    if core ~= "" then
        for _, rt in ipairs(roomTypes) do
            if M.coreName(rt.name) == core then return rt end
        end
    end
    for _, rt in ipairs(roomTypes) do
        if #rt.name <= #cleaned and cleaned:sub(1, #rt.name) == rt.name then return rt end
    end
    for _, rt in ipairs(roomTypes) do
        if #cleaned <= #rt.name and rt.name:sub(1, #cleaned) == cleaned then return rt end
    end
    if core ~= "" then
        for _, rt in ipairs(roomTypes) do
            local rtc = M.coreName(rt.name)
            if rtc ~= "" then
                if #rtc <= #core and core:sub(1, #rtc) == rtc then return rt end
                if #core <= #rtc and rtc:sub(1, #core) == core then return rt end
            end
        end
    end
    return nil
end

-- ==================== 数据预取（一次读库，内存过滤） ====================

-- 预取门店数据：{ orders, roomTypes, rooms }；beds JSON 解析进 _beds
function M.loadCache(orm, sid, json)
    local cache = { orders = {}, roomTypes = {}, rooms = {} }

    local oRes = state.orm().table({"orders"}).where({store_id = sid}).find({}).exec("base", false)
    if oRes.err == nil then cache.orders = oRes.res or {} end

    local rtRes = state.orm().table({"room_types"}).where({store_id = sid}).find({}).exec("base", false)
    if rtRes.err == nil then
        for _, t in ipairs(rtRes.res or {}) do
            if t.archived == nil or tonumber(t.archived) == 0 then
                cache.roomTypes[#cache.roomTypes + 1] = t
            end
        end
    end

    local rRes = state.orm().table({"rooms"}).where({store_id = sid}).find({}).exec("base", false)
    if rRes.err == nil then
        for _, r in ipairs(rRes.res or {}) do
            r._beds = nil
            if r.beds ~= nil and r.beds ~= "" then
                local ok, arr = pcall(json.decode, r.beds)
                if ok and type(arr) == "table" and next(arr) ~= nil then r._beds = arr end
            end
            cache.rooms[#cache.rooms + 1] = r
        end
    end
    return cache
end

-- ==================== 保洁状态判定 ====================

-- 单元是否待打扫：床位单元看 beds[].status；整房单元看 base_status
-- （分房不因脏而拒绝，但排序干净优先、结果带 pendingClean 提示前台打扫）
function M.unitDirty(room, bedName)
    if bedName ~= nil then
        for _, b in ipairs(room._beds or {}) do
            if tostring(b.name or "") == tostring(bedName) then
                return tostring(b.status or "") == "dirty"
            end
        end
        return false
    end
    return tostring(room.base_status or "") == "dirty"
end

-- 房间是否含待打扫单元：整房看 base_status；床位房看任一床位 status='dirty'
function M.roomHasDirtyUnit(room)
    if room._beds ~= nil and next(room._beds) ~= nil then
        for _, b in ipairs(room._beds) do
            if tostring(b.status or "") == "dirty" then return true end
        end
        return false
    end
    return tostring(room.base_status or "") == "dirty"
end

-- ==================== 内存占用判定 ====================

-- 订单是否占用期与 [checkIn, checkOut) 重叠（活跃 = booked/checked_in）
local function overlaps(o, checkIn, checkOut)
    if o.status ~= "booked" and o.status ~= "checked_in" then return false end
    return tostring(o.check_in_date or "") < checkOut and tostring(o.check_out_date or "") > checkIn
end

-- 房间在 [checkIn, checkOut) 的占用情况（基于内存 orders）
-- bedMode: true=床位房按床位分 / false=整房预订；nil=按房间 beds 字段推断（兼容旧调用）
-- 返回 { whole = true(整房空闲), freeBeds = nil }（整房预订）
--      { whole = false, freeBeds = {"床位A", …} }（床位房，可能为空表）
function M.roomVacancy(cache, room, checkIn, checkOut, bedMode)
    local wholeBlocked = false
    local busy = {}
    for _, o in ipairs(cache.orders) do
        if tostring(o.room_id) == tostring(room.id) and overlaps(o, checkIn, checkOut) then
            if o.unit == nil or o.unit == "" or o.unit == "room" then
                wholeBlocked = true
            else
                busy[tostring(o.bed_name or "")] = true
            end
        end
    end

    if bedMode == nil then bedMode = (room._beds ~= nil and next(room._beds) ~= nil) end
    -- 整房预订：整间房作为一个可订单元，床位配置不参与
    if bedMode == false then
        return { whole = not wholeBlocked, freeBeds = nil }
    end
    -- 床位房：没有床位配置的房间不可作为整房占用，避免误占整间
    if room._beds == nil or next(room._beds) == nil then
        return { whole = false, freeBeds = {} }
    end
    local free = {}
    if not wholeBlocked then
        for _, b in ipairs(room._beds) do
            if not busy[tostring(b.name or "")] then free[#free + 1] = tostring(b.name) end
        end
    end
    -- 同房内干净床位优先：待保洁床位垫底，有干净床先分干净床
    table.sort(free, function(x, y)
        local dx, dy = M.unitDirty(room, x), M.unitDirty(room, y)
        if dx ~= dy then return dy end  -- 脏的后排
        return false
    end)
    return { whole = false, freeBeds = free }
end

-- ==================== 订单号与已分配查询 ====================

-- 美团订单对应系统订单号基准（多间再加 -2/-3…）
function M.baseOrderNo(extOrderId)
    return "MT" .. tostring(extOrderId)
end

-- 查某美团订单已生成的系统订单行（含多间，基于内存 orders）
function M.findLinkedOrders(cache, sid, extOrderId)
    local base = M.baseOrderNo(extOrderId)
    local list = {}
    for _, o in ipairs(cache.orders) do
        if tostring(o.store_id) == tostring(sid) then
            local no = tostring(o.order_no or "")
            if no == base then
                list[#list + 1] = o
            elseif no:sub(1, #base) == base then
                -- 多间房：MT{单号}-2/-3…；用前缀 + 纯数字尾判断，
                -- 避免美团单号自带 -00002 时被正则误剥成 mt
                local tail = no:sub(#base + 1)
                if tail:match("^%-%d+$") then list[#list + 1] = o end
            end
        end
    end
    return list
end

-- ==================== 房间释放 ====================

-- 房间无其他活跃订单时置 clean（与 status.patch 联动口径一致；排除刚取消的单）
local function releaseRoomIfIdle(orm, sid, roomId, excludeOrderIds, cache)
    local excl = {}
    for _, id in ipairs(excludeOrderIds or {}) do excl[tostring(id)] = true end
    for _, o in ipairs(cache.orders) do
        if tostring(o.room_id) == tostring(roomId)
            and tostring(o.store_id) == tostring(sid)
            and (o.status == "booked" or o.status == "checked_in")
            and not excl[tostring(o.id)] then
            return  -- 还有其他活跃单，不动房态
        end
    end
    state.orm().table({"rooms"}).where({store_id = sid, id = roomId})
        .update({{base_status = "clean", updated_at = now()}})
        .exec("base", false)
end

-- ==================== 主入口 ====================

-- 分配单条美团订单
-- @param mtRow  mt_orders 行
-- @param sid    门店 id（number）
-- @param orm    state.orm()
-- @param json   json 模块（解析 beds）
-- @param cache  可选预取数据（缺省现查，批量调用请传共享 cache）
-- @return { ok, action, rooms, beds, orderIds, reason }
--   action: created（新建占用单）/ updated（已有单同步状态）/ cancelled（取消释放）/ skipped（无需处理）
function M.assignOne(mtRow, sid, orm, json, cache)
    local extOrderId = tostring(mtRow.ext_order_id or "")
    local checkIn = tostring(mtRow.check_in or "")
    local checkOut = tostring(mtRow.check_out or "")

    local function fail(reason)
        return { ok = false, action = "skipped", rooms = {}, beds = {}, orderIds = {}, reason = reason }
    end

    if extOrderId == "" then return fail("缺少订单号") end
    if checkIn == "" or checkOut == "" then return fail("缺少入住/离店日期") end
    if checkOut <= checkIn then return fail("离店日期不晚于入住日期") end

    cache = cache or M.loadCache(orm, sid, json)

    -- 1. 已有系统单：同步状态（取消联动释放），不再重新分房
    local linked = M.findLinkedOrders(cache, sid, extOrderId)
    local mapped = M.mapStatus(mtRow.status)
    if next(linked or {}) ~= nil then
        local activeIds = {}
        local roomIds = {}
        local dirtyRooms = {}
        for _, o in ipairs(linked) do
            activeIds[#activeIds + 1] = o.id
            roomIds[tostring(o.room_id)] = o.room_id
        end
        if mapped == "cancelled" then
            for _, o in ipairs(linked) do
                if o.status ~= "cancelled" then
                    state.orm().table({"orders"}).where({store_id = sid, id = o.id})
                        .update({{status = "cancelled", updated_at = now()}}).exec("base", false)
                    dirtyRooms[tostring(o.room_id)] = o.room_id
                    -- 同步内存缓存，避免同批后续单误判占用
                    o.status = "cancelled"
                end
            end
            for _, rid in pairs(dirtyRooms) do
                releaseRoomIfIdle(orm, sid, rid, activeIds, cache)
            end
            return { ok = true, action = "cancelled", rooms = {}, beds = {}, orderIds = activeIds }
        end
        -- 状态同步（占用单元不变）
        local changed = false
        for _, o in ipairs(linked) do
            if o.status ~= mapped then
                state.orm().table({"orders"}).where({store_id = sid, id = o.id})
                    .update({{status = mapped, updated_at = now()}}).exec("base", false)
                o.status = mapped
                changed = true
            end
        end
        local rooms = {}
        for _, rid in pairs(roomIds) do
            for _, r in ipairs(cache.rooms) do
                if tostring(r.id) == tostring(rid) then
                    rooms[#rooms + 1] = tostring(r.room_number or "")
                    break
                end
            end
        end
        return { ok = true, action = changed and "updated" or "skipped", rooms = rooms, beds = {}, orderIds = activeIds }
    end

    -- 2. 取消类新单不生成占用
    if mapped == "cancelled" then
        return { ok = true, action = "skipped", rooms = {}, beds = {}, orderIds = {}, reason = "已取消/已退款订单不占房" }
    end

    -- 3. 房型匹配
    local rt = M.matchRoomType(mtRow.room_name, cache.roomTypes)
    if rt == nil then
        return fail("未匹配到本地房型：" .. M.cleanRoomName(mtRow.room_name))
    end

    -- 房型预订方式：mode='bed' 按床位分，mode='room' 按整房分；老数据无 mode 时按房间 beds 推断
    local bedMode = nil
    if rt.mode ~= nil and rt.mode ~= "" then bedMode = (rt.mode == "bed") end

    -- 4. 候选房间（维修房不参与；干净房优先、待保洁垫底；同级按楼层、房号升序）
    local rooms = {}
    for _, r in ipairs(cache.rooms) do
        if tonumber(r.room_type_id) == tonumber(rt.id)
            and (r.base_status == nil or r.base_status ~= "repair") then
            rooms[#rooms + 1] = r
        end
    end
    if next(rooms) == nil then return fail("房型「" .. rt.name .. "」下没有可用房间") end
    table.sort(rooms, function(a, b)
        -- 待打扫的房间垫底（床位房按是否有脏床判定）
        local da = M.roomHasDirtyUnit(a)
        local db = M.roomHasDirtyUnit(b)
        if da ~= db then return db end
        if a.floor ~= b.floor then return (a.floor or 0) < (b.floor or 0) end
        local na, nb = tonumber(a.room_number), tonumber(b.room_number)
        if na ~= nil and nb ~= nil then return na < nb end
        return tostring(a.room_number) < tostring(b.room_number)
    end)

    -- 5. 逐候选单元推算空位（先探明全部可分配单元，凑不齐整单拒绝，防部分占用）
    local need = math.floor(tonumber(mtRow.room_count) or 1)
    if need < 1 then need = 1 end
    if need > 20 then need = 20 end
    local picked = {}   -- { {room=…, bed=…|nil} }
    local have = 0
    for _, room in ipairs(rooms) do
        local vac = M.roomVacancy(cache, room, checkIn, checkOut, bedMode)
        if vac.whole then
            have = have + 1
            if #picked < need then picked[#picked + 1] = { room = room, bed = nil } end
        else
            have = have + #(vac.freeBeds or {})
            for _, bedName in ipairs(vac.freeBeds or {}) do
                if #picked < need then picked[#picked + 1] = { room = room, bed = bedName } end
            end
        end
    end
    if #picked < need then
        return fail(string.format("该时段「%s」仅剩 %d 个可订单元（需要 %d 个）", rt.name, have, need))
    end

    -- 6. 落库：每单元一张系统订单（MT{单号} / MT{单号}-2 …）
    local base = M.baseOrderNo(extOrderId)
    local amount = tonumber(mtRow.base_price) or 0
    local createdIds = {}
    local assignedRooms = {}
    local assignedBeds = {}
    local pendingClean = {}   -- 分到待打扫单元的提示列表："101-1床" / "102"
    for i, pick in ipairs(picked) do
        local orderNo = i == 1 and base or (base .. "-" .. i)
        state.orm().table({"orders"}).create({{
            store_id = sid,
            order_no = orderNo,
            room_id = pick.room.id,
            unit = pick.bed ~= nil and "bed" or "room",
            bed_name = pick.bed,
            guest_name = (mtRow.guest_name ~= nil and mtRow.guest_name ~= "") and mtRow.guest_name or "美团客人",
            phone = mtRow.guest_phone or "",
            check_in_date = checkIn,
            check_out_date = checkOut,
            status = mapped,
            source = "meituan",
            amount = amount,
            deposit = 0,
            remark = "美团订单自动分房",
        }}).exec("base")
        -- create 返回行形状不稳定，统一按 order_no 回读（orders/_.post.lua 同款做法）
        local fresh = state.orm().table({"orders"}).where({store_id = sid, order_no = orderNo}).first({}).exec("base", false)
        if fresh.err == nil and type(fresh.res) == "table" and next(fresh.res) ~= nil then
            local row = fresh.res[1] or fresh.res
            createdIds[#createdIds + 1] = row.id
            -- 同步内存缓存，避免同批后续单重复分到该单元
            cache.orders[#cache.orders + 1] = row
        end
        assignedRooms[#assignedRooms + 1] = tostring(pick.room.room_number or "")
        if pick.bed ~= nil then assignedBeds[#assignedBeds + 1] = pick.bed end
        if M.unitDirty(pick.room, pick.bed) then
            local label = tostring(pick.room.room_number or "")
            if pick.bed ~= nil then label = label .. "-" .. tostring(pick.bed) .. "床" end
            pendingClean[#pendingClean + 1] = label
        end
    end
    if #createdIds == 0 then return fail("占用订单写入失败") end
    return { ok = true, action = "created", rooms = assignedRooms, beds = assignedBeds, orderIds = createdIds, pendingClean = pendingClean }
end

-- 批量分配（全量同步语义：未分配的创建占用单，已分配的同步状态，取消单释放房间）
-- @return { assigned, updated, cancelled, skipped, failed, results = { {orderId, action, rooms, beds, reason} } }
function M.assignMany(mtRows, sid, orm, json)
    local cache = M.loadCache(orm, sid, json)
    local stat = { assigned = 0, updated = 0, cancelled = 0, skipped = 0, failed = 0 }
    local results = {}
    for _, row in ipairs(mtRows or {}) do
        local r = M.assignOne(row, sid, orm, json, cache)
        if r.ok then
            if r.action == "created" then stat.assigned = stat.assigned + 1
            elseif r.action == "updated" then stat.updated = stat.updated + 1
            elseif r.action == "cancelled" then stat.cancelled = stat.cancelled + 1
            else stat.skipped = stat.skipped + 1 end
        else
            stat.failed = stat.failed + 1
        end
        results[#results + 1] = {
            orderId = tostring(row.ext_order_id or ""),
            action = r.action,
            rooms = r.rooms,
            beds = r.beds,
            pendingClean = r.pendingClean or {},
            reason = r.reason or ""
        }
    end
    stat.results = results
    return stat
end

return M

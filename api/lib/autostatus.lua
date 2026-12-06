-- @desc 订单状态自动流转（惰性触发）：按门店设置的入住/退房时间推进 booked/checked_in 订单。
--       无定时器机制，读取侧（GET /orders、GET /analytics/dashboard）进入时执行：
--       - 自动入住：booked 且 (入住日 < 今日 或 入住日=今日且当前时间 ≥ 入住时间) → checked_in
--       - 自动退房：booked/checked_in 且 (退房日 < 今日 或 退房日=今日且当前时间 ≥ 退房时间)
--         → checked_out；退房联动：床位单仅标记该床位 dirty（beds JSON status 字段），
--         整房单房间无其他活跃订单时置 dirty（与 status.patch 同口径）
--       幂等：已流转的订单不重复处理；事务写入。
local M = {}

local state = require("state")
local bedstatus = require("bedstatus")

local DEFAULT_CHECKIN = "12:00"
local DEFAULT_CHECKOUT = "14:00"

local function validHM(s) return type(s) == "string" and s:match("^%d%d:%d%d$") ~= nil end

-- 读取门店设置（无记录/格式非法时回退默认 12:00 / 14:00）
function M.settings(sid)
    local res = state.orm().table({"store_settings"}).where({store_id = sid}).first({}).exec("base")
    local row = nil
    if res.err == nil and type(res.res) == "table" and next(res.res) ~= nil then
        row = res.res[1] or res.res
    end
    local ci = row and row.checkin_time or nil
    local co = row and row.checkout_time or nil
    if not validHM(ci) then ci = DEFAULT_CHECKIN end
    if not validHM(co) then co = DEFAULT_CHECKOUT end
    return ci, co
end

-- 单订单的目标状态：退房优先（到退房时点未入住也直接结算离场）
local function targetStatus(o, today, nowHM, ciHM, coHM)
    local dueOut = o.check_out_date < today or (o.check_out_date == today and nowHM >= coHM)
    if dueOut then return "checked_out" end
    local dueIn = o.check_in_date < today or (o.check_in_date == today and nowHM >= ciHM)
    if dueIn and o.status == "booked" then return "checked_in" end
    return nil
end

-- 执行流转；nowDate/nowHM 可由服务函数/测试注入（默认取服务器当前时间）
-- json 可选：床位标脏需要 JSON 编解码；API 路由环境传入注入的 json 全局，
-- 缺省时尝试 require("json")，仍不可用则床位单退房不标脏（退化为仅状态流转）
-- 返回 { checked_in = n, checked_out = n, dirty_rooms = n, dirty_beds = n }
function M.run(sid, nowDate, nowHM, json)
    nowDate = nowDate or os.date("%Y-%m-%d")
    nowHM = nowHM or os.date("%H:%M")
    local ciHM, coHM = M.settings(sid)

    local jsonMod = json
    if jsonMod == nil then
        local ok, j = pcall(require, "json")
        if ok then jsonMod = j end
    end

    -- 候选：本门店全部订单后内存过滤未终态（订单量小无性能顾虑；
    -- 历史：旧 libstate raw where 跨查询泄漏时期的规避写法，新版已修复）
    local res = state.orm().table({"orders"})
        .where({store_id = sid})
        .find({}).exec("base")
    if res.err ~= nil or res.res == nil then
        return { checked_in = 0, checked_out = 0, dirty_rooms = 0 }
    end
    local active = {}
    for _, o in ipairs(res.res or {}) do
        if o.status == "booked" or o.status == "checked_in" then
            active[#active + 1] = o
        end
    end

    -- 计划流转列表
    local plans = {}
    for _, o in ipairs(active) do
        local target = targetStatus(o, nowDate, nowHM, ciHM, coHM)
        if target ~= nil and target ~= o.status then
            plans[#plans + 1] = { o = o, target = target }
        end
    end
    if #plans == 0 then
        return { checked_in = 0, checked_out = 0, dirty_rooms = 0 }
    end

    -- 每房间流转后剩余活跃订单数（注意：订单更新在事务里，计数不能用未提交的库，须内存计算）
    local activeAfter = {}
    for _, o in ipairs(active) do
        local st = o.status
        for _, p in ipairs(plans) do
            if p.o.id == o.id then st = p.target break end
        end
        if st == "booked" or st == "checked_in" then
            local rid = tostring(o.room_id)
            activeAfter[rid] = (activeAfter[rid] or 0) + 1
        end
    end

    local now = os.date("%Y-%m-%d %H:%M:%S")
    local steps = {}
    local stats = { checked_in = 0, checked_out = 0, dirty_rooms = 0 }
    local dirtyDone = {}

    for _, p in ipairs(plans) do
        local o = p.o
        steps[#steps + 1] = state.orm().table({"orders"})
            .where({"store_id = ? AND id = ?", sid, o.id})
            .update({{status = p.target, updated_at = now}}).data
        if p.target == "checked_in" then
            stats.checked_in = stats.checked_in + 1
        else
            stats.checked_out = stats.checked_out + 1
            local rid = tostring(o.room_id)
            if o.unit == "bed" and o.bed_name ~= nil and o.bed_name ~= "" then
                -- 床位单退房：仅标记该床位 dirty（退一张床只脏一张床）
                if jsonMod ~= nil then
                    local bs = bedstatus.bedStep(sid, o.room_id, o.bed_name, true, now, jsonMod)
                    if bs ~= nil then
                        steps[#steps + 1] = bs
                        stats.dirty_beds = stats.dirty_beds + 1
                    end
                end
            elseif (activeAfter[rid] or 0) == 0 and not dirtyDone[rid] then
                -- 整房单退房联动：该房间流转后无其他活跃订单时置 dirty（每房间只置一次）
                dirtyDone[rid] = true
                steps[#steps + 1] = state.orm().table({"rooms"})
                    .where({"store_id = ? AND id = ?", sid, o.room_id})
                    .update({{base_status = "dirty", updated_at = now}}).data
                stats.dirty_rooms = stats.dirty_rooms + 1
            end
        end
    end

    local tx = state.orm().transaction(steps).exec("base")
    if tx.err ~= nil then
        return { checked_in = 0, checked_out = 0, dirty_rooms = 0, err = tostring(tx.err) }
    end
    return stats
end

return M

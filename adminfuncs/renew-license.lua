-- @desc 激活码续约（superadmin 服务函数）：POST /superadmin/func/renew-license/run
--       语义：给指定激活码调整时长 months += delta（delta 支持负号，可扣减纠错）。
--       码已被兑换时：除调整码记录外，同步延长兑换账号 staff.expires_at += delta 月
--       （负数即扣减账号有效期），保证「为激活码续约」对已开通账号同样生效。
-- @param code   string 激活码（必填，忽略大小写与首尾空格）
-- @param months number 续约时长（月），支持负号（如 -1 = 扣 1 个月）
-- @result {data={code, months(调整后), status, used_by_staff_id, account_expires_at(已兑换时)}}
local common = require("common")

-- 参数兼容两种形态：{"params": {...}}（superadmin UI/curl）或顶层平铺（测试框架无法传嵌套 map）
local function pick(key)
    local params = ctx.req("params")
    if type(params) == "table" then
        local v = params[key]
        if v ~= nil then return v end
    end
    local v = ctx.req(key)
    if v == "MAGIC_NOMODELFIELD" or v == "NOVALUE" then return nil end
    return v
end

local function trim(s) return (tostring(s or ""):gsub("^%s+", ""):gsub("%s+$", "")) end

local code = trim(pick("code")):upper()
local delta = tonumber(pick("months"))
if code == "" or delta == nil or delta == 0 then
    ctx.json(400, {msg = "code 必填，months 必须为非 0 数字（支持负号）"})
    return
end

local res = state.orm().table({"activation_codes"}).where({code = code}).first({}).exec("base")
if res.err ~= nil or next(res.res or {}) == nil then
    ctx.json(404, {msg = "激活码不存在"})
    return
end
local row = res.res[1] or res.res

local newMonths = (tonumber(row.months) or 0) + delta
if newMonths < 0 then newMonths = 0 end

-- 月份加减（Lua os.time 对越界字段自动进位：month=14 → 次年 2 月）
local function add_months(dstr, n)
    if dstr == nil or dstr == "" then return nil end
    local ts = tonumber(dstr)
    if ts == nil then
        local y, mo, d, h, mi, s = tostring(dstr):match("^(%d+)-(%d+)-(%d+) (%d+):(%d+):(%d+)")
        if y == nil then return nil end
        ts = os.time({year = tonumber(y), month = tonumber(mo), day = tonumber(d),
                      hour = tonumber(h), min = tonumber(mi), sec = tonumber(s)})
    end
    local t = os.date("*t", ts)
    t.month = t.month + n
    return os.date("%Y-%m-%d %H:%M:%S", os.time(t))
end

local update = {months = newMonths, updated_at = os.date("%Y-%m-%d %H:%M:%S")}

-- 有效期基准归一：正常路径 expires_at 为 TEXT 列读回的 "YYYY-MM-DD HH:MM:SS" 字符串。
-- 防御分支：若驱动读回数值时间戳（列被改回 DATETIME 时发生，且该数值带 +8h 偏移），
-- 按「显示 wall time = 存入字符串 + 8h」的实测规律回推。
local function norm_expiry(v)
    if v == nil or v == "" then return nil end
    if type(v) == "number" then
        return os.date("%Y-%m-%d %H:%M:%S", v - 8 * 3600)
    end
    return tostring(v)
end

-- 码已兑换：同步调整兑换账号有效期（基于其当前 expires_at，NULL/已过期按 now 起算）
local accountExpiresAt
if row.status == "used" and row.used_by_staff_id ~= nil then
    local staffRes = state.orm().table({"staff"}).where({id = row.used_by_staff_id}).first({}).exec("base")
    local staff = (staffRes.err == nil and next(staffRes.res or {}) ~= nil) and (staffRes.res[1] or staffRes.res) or nil
    if staff ~= nil then
        local now = os.date("%Y-%m-%d %H:%M:%S")
        local base = norm_expiry(staff.expires_at)
        -- 负数扣减也以原到期时间为基准（可能扣成过去 = 立即过期）
        if base == nil or base == "" or (delta > 0 and base < now) then
            base = now
        end
        accountExpiresAt = add_months(base, delta)
        state.orm().table({"staff"})
            .where({id = staff.id})
            .update({expires_at = accountExpiresAt, updated_at = now})
            .exec("base", false)
    end
end

-- 注意：update 只能含 activation_codes 真实列（塞入响应附加字段会让整条 UPDATE 静默失败）
state.orm().table({"activation_codes"})
    .where({id = row.id})
    .update(update)
    .exec("base", false)

ctx.json(200, {
    data = {
        code = row.code,
        months = newMonths,
        status = row.status,
        used_by_staff_id = row.used_by_staff_id,
        account_expires_at = accountExpiresAt
    }
})

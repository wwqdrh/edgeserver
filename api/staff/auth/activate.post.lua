-- 功能：POST /api/staff/auth/activate 激活码兑换（延长账号有效期，需登录）
-- middlewares=jwt;tenant;audit
--       场景：试用到期账号被路由守卫拦到待激活页，输入管理员发放的激活码兑换。
--       规则：码 unused → staff.expires_at = max(now, 原到期) + code.months 月，码置 used；
--             码 used/disabled/不存在 → 400；兑换成功返回新到期时间。
-- request=[
--   {"name": "json@code", "type": "string", "required": true}
-- ]
-- description=激活码兑换；一次性消费，延长当前登录账号有效期（月）
-- tags=staff

local common = require("common").bind(ctx, json)
local arg = common.arg

local user = common.user()
if user == nil then
    ctx.json(401, {msg = "请先登录"})
    return
end

local function trim(s) return (tostring(s or ""):gsub("^%s+", ""):gsub("%s+$", "")) end
local code = trim(arg("code")):upper()
if code == "" then
    ctx.json(400, {msg = "请输入激活码"})
    return
end

-- 激活码查存
local res = state.orm().table({"activation_codes"}).where({code = code}).first({}).exec("base")
if res.err ~= nil or next(res.res or {}) == nil then
    ctx.json(400, {msg = "激活码无效，请核对后重试"})
    return
end
local lic = res.res[1] or res.res

if lic.status == "used" then
    ctx.json(400, {msg = "该激活码已被使用"})
    return
end
if lic.status ~= "unused" then
    ctx.json(400, {msg = "该激活码已失效"})
    return
end

-- 当前账号
local staffRes = state.orm().table({"staff"}).where({id = user.id}).first({}).exec("base")
if staffRes.err ~= nil or next(staffRes.res or {}) == nil then
    ctx.json(401, {msg = "登录状态异常，请重新登录"})
    return
end
local staff = staffRes.res[1] or staffRes.res

-- 月份加减（Lua os.time 对越界字段自动进位）
local function add_months(dstr, n)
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

local now = os.date("%Y-%m-%d %H:%M:%S")
-- 兑换基准：原有效期未过期则顺延，已过期/未设置从 now 起算。
-- expires_at 为 TEXT 列（字符串），直接字符串比较；数值（列被改回 DATETIME 的防御分支）
-- 按驱动「读回数值显示 = 存入字符串 + 8h」的实测规律回推。
local base = staff.expires_at
if type(base) == "number" then
    base = os.date("%Y-%m-%d %H:%M:%S", base - 8 * 3600)
end
if base == nil or base == "" or tostring(base) < now then
    base = now
end
local newExpiry = add_months(base, tonumber(lic.months) or 0)
if newExpiry == nil then
    ctx.json(500, {msg = "有效期计算失败"})
    return
end

-- 消费激活码 + 延长账号有效期
state.orm().table({"activation_codes"})
    .where({id = lic.id})
    .update({
        status = "used",
        used_by_staff_id = staff.id,
        used_at = now,
        updated_at = now
    })
    .exec("base", false)

state.orm().table({"staff"})
    .where({id = staff.id})
    .update({expires_at = newExpiry, updated_at = now})
    .exec("base", false)

ctx.json(200, {
    msg = "激活成功",
    accountExpiresAt = newExpiry,
    addedMonths = tonumber(lic.months)
})

-- 功能：POST /api/staff/auth/login 门店账号登录（免鉴权，jwt whitelist）
-- middlewares=audit
--       校验 argon2id 密码 → 签发 JWT，claims.user 携带 store_id（tenant 中间件据此注入）
--       两种登录模式：
--       ① 不传 hotelName（App 两要素）：手机号 + 密码 → 默认绑定列表第一个启用门店，响应带 stores 全量绑定列表
--       ② 传 hotelName（扩展三要素）：手机号 + 密码 + 美团酒店名称，在绑定门店中按名称精确匹配
--       门店归属：staff_stores 多店绑定表（stores.staff_id 仅标记店主，登录不依赖）
-- request=[
--   {"name": "json@phone", "type": "string", "required": true},
--   {"name": "json@password", "type": "string", "required": true},
--   {"name": "json@hotelName", "type": "string"}
-- ]
-- description=门店账号登录；手机号全局唯一定位账号，一个账号可绑定多家酒店（响应 stores 列表供切换）
-- tags=staff

local common = require("common").bind(ctx, json)
local arg = common.arg

-- 首尾空格清理（手机号/酒店名称防误输入；密码保持原样）
local function trim(s) return (tostring(s or ""):gsub("^%s+", ""):gsub("%s+$", "")) end

local phone = trim(arg("phone"))
local password = arg("password")
local hotelName = trim(arg("hotelName"))
if phone == nil or phone == "" or password == nil or password == "" then
    ctx.json(400, {msg = "手机号、密码必填"})
    return
end

local res = state.orm().table({"staff"}).where({phone = phone}).first({}).exec("base")
if res.err ~= nil or next(res.res) == nil then
    ctx.json(400, {msg = "账号或密码错误"})
    return
end
local staff = res.res[1] or res.res

if not state.password_check(password, staff.password_hash) then
    ctx.json(400, {msg = "账号或密码错误"})
    return
end

-- 账号绑定的全部门店（按 id 正序，第一个启用门店为登录默认门店）
local boundRes = state.orm().table({"stores"})
    .where({"id IN (SELECT store_id FROM staff_stores WHERE staff_id = ?)", staff.id})
    .find({}).exec("base")
if boundRes.err ~= nil then
    ctx.json(500, {msg = "门店查询失败"})
    return
end
-- 显式按 id 升序（ORM order 与 raw where 组合不可靠），第一个启用门店为登录默认店
local stores = boundRes.res or {}
table.sort(stores, function(a, b) return tonumber(a.id) < tonumber(b.id) end)
if #stores == 0 then
    ctx.json(400, {msg = "该账号未绑定任何门店，请联系站长"})
    return
end

local store
if hotelName ~= nil and hotelName ~= "" then
    -- 扩展三要素模式：在绑定门店中按美团酒店名称精确匹配
    for _, s in ipairs(stores) do
        if s.mt_hotel_name == hotelName then store = s end
    end
    if store == nil then
        -- 区分「未绑定美团酒店」与「名称不匹配」
        for _, s in ipairs(stores) do
            if s.mt_hotel_name == nil or s.mt_hotel_name == "" then
                ctx.json(400, {msg = "门店尚未绑定美团酒店，请联系站长完成绑定"})
                return
            end
        end
        ctx.json(400, {msg = "美团酒店名称不匹配"})
        return
    end
else
    -- App 两要素模式：默认第一个启用门店
    for _, s in ipairs(stores) do
        if s.status == "active" then store = s end
    end
    if store == nil then
        ctx.json(403, {msg = "门店已停用，请联系平台"})
        return
    end
end

if store.status ~= "active" then
    ctx.json(403, {msg = "门店已停用，请联系平台"})
    return
end

-- 三要素模式下美团酒店名称须已绑定（扩展采集上报依赖 mt_hotel_name 一致）
if hotelName ~= nil and hotelName ~= "" and (store.mt_hotel_name == nil or store.mt_hotel_name == "") then
    ctx.json(400, {msg = "门店尚未绑定美团酒店，请联系站长完成绑定"})
    return
end

local tokenData, err = ctx.middleware("jwt", "token", {
    user = {
        id = staff.id,
        sub = staff.id,                 -- audit 中间件从 claims.user.sub 提取操作者 uid
        nickname = staff.nickname,
        role = staff.role,
        store_id = store.id,            -- ★ 租户身份：tenant 中间件读取此字段
        store_name = store.name
    }
})
if err ~= nil or tokenData == nil then
    ctx.json(400, {msg = "登录失败，请重试"})
    return
end

local function storeBrief(s)
    return {id = s.id, name = s.name, code = s.code, status = s.status}
end

local briefs = {}
for _, s in ipairs(stores) do
    table.insert(briefs, storeBrief(s))
end

ctx.json(200, {
    msg = "登录成功",
    accessToken = tokenData.token,
    refreshToken = tokenData.refreshToken,
    staff = {id = staff.id, nickname = staff.nickname, role = staff.role, phone = staff.phone},
    accountExpiresAt = staff.expires_at,    -- 账号有效期（NULL=永久；前端据此拦截待激活页）
    store = {id = store.id, name = store.name, code = store.code, mtHotelName = store.mt_hotel_name},
    stores = briefs
})

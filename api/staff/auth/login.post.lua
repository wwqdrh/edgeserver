-- 功能：POST /api/staff/auth/login 门店账号登录（免鉴权，jwt whitelist）
-- middlewares=audit
--       校验 argon2id 密码 + 美团酒店名称 → 签发 JWT，claims.user 携带 store_id（tenant 中间件据此注入）
--       登录三要素：手机号 + 密码 + 美团酒店名称（stores.mt_hotel_name，由 superadmin 服务函数绑定）
-- request=[
--   {"name": "json@phone", "type": "string", "required": true},
--   {"name": "json@password", "type": "string", "required": true},
--   {"name": "json@hotelName", "type": "string", "required": true}
-- ]
-- description=门店账号登录；手机号全局唯一定位门店，美团酒店名称须与门店绑定一致
-- tags=staff

local common = require("common").bind(ctx, json)
local arg = common.arg

-- 首尾空格清理（手机号/酒店名称防误输入；密码保持原样）
local function trim(s) return (tostring(s or ""):gsub("^%s+", ""):gsub("%s+$", "")) end

local phone = trim(arg("phone"))
local password = arg("password")
local hotelName = trim(arg("hotelName"))
if phone == nil or phone == "" or password == nil or password == "" or hotelName == nil or hotelName == "" then
    ctx.json(400, {msg = "手机号、密码、美团酒店名称均必填"})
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

-- 门店归属：stores.staff_id = 店主账号外键（staff 表不存 store_id，单边绑定）
local storeRes = state.orm().table({"stores"}).where({staff_id = staff.id}).first({}).exec("base")
if storeRes.err ~= nil or next(storeRes.res) == nil then
    ctx.json(400, {msg = "该账号未关联门店，请联系站长"})
    return
end
local store = storeRes.res[1] or storeRes.res
if store.status ~= "active" then
    ctx.json(403, {msg = "门店已停用，请联系平台"})
    return
end

-- 登录三要素之三：美团酒店名称须与门店绑定一致（未绑定 / 不匹配均拒绝）
if store.mt_hotel_name == nil or store.mt_hotel_name == "" then
    ctx.json(400, {msg = "门店尚未绑定美团酒店，请联系站长完成绑定"})
    return
end
if store.mt_hotel_name ~= hotelName then
    ctx.json(400, {msg = "美团酒店名称不匹配"})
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
ctx.json(200, {
    msg = "登录成功",
    accessToken = tokenData.token,
    refreshToken = tokenData.refreshToken,
    staff = {id = staff.id, nickname = staff.nickname, role = staff.role, phone = staff.phone},
    store = {id = store.id, name = store.name, code = store.code, mtHotelName = store.mt_hotel_name}
})

-- @desc 创建店铺绑定：校验手机号 + 密码后，把美团酒店名称绑定到账号所属门店（stores.mt_hotel_name）
-- @param phone string 门店账号手机号
-- @param password string 门店账号密码（明文，仅用于校验，不落库不返回）
-- @param hotelName string 美团酒店名称（登录三要素之一；绑定后登录必须传一致值）
-- @result 返回 {data={store={id,name,code,mt_hotel_name}}}
-- 说明：登录三要素 = 手机号 + 密码 + 美团酒店名称；门店未绑定（mt_hotel_name 为空）时登录被拒绝。
--       重复执行为覆盖绑定（换绑），同样需要通过账号密码校验。
local state = require("state")

local params = ctx.req("params") or {}
local phone = tostring(params.phone or "")
local password = tostring(params.password or "")
local hotelName = tostring(params.hotelName or "")

if phone == "" or password == "" or hotelName == "" then
    ctx.json(400, {msg = "phone / password / hotelName 均不能为空"})
    return
end

-- 1. 手机号定位账号 + 密码校验（与登录同一 argon2id 校验）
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

-- 2. 定位所属门店
local storeRes = state.orm().table({"stores"}).where({id = staff.store_id}).first({}).exec("base")
if storeRes.err ~= nil or next(storeRes.res) == nil then
    ctx.json(400, {msg = "所属门店不存在"})
    return
end
local store = storeRes.res[1] or storeRes.res

-- 3. 写入美团酒店名称绑定（覆盖式，支持换绑）
local upd = state.orm().table({"stores"}).where({id = store.id}).update({
    mt_hotel_name = hotelName,
    updated_at = os.date("%Y-%m-%d %H:%M:%S")
}).exec("base")
if upd.err ~= nil then
    ctx.json(500, {msg = "绑定写入失败: " .. tostring(upd.err)})
    return
end

ctx.json(200, {data = {
    store = {id = store.id, name = store.name, code = store.code, mt_hotel_name = hotelName},
    staff = {id = staff.id, phone = staff.phone, nickname = staff.nickname}
}})

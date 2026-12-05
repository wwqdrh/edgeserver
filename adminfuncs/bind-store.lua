-- @desc 门店注册（superadmin 服务函数）：手机号 + 密码 + 美团酒店名称 开店
--       注册校验：手机号已注册 → 报错；美团酒店名称已被其他门店占用 → 报错
--       未注册则新建门店 + 店主账号（stores.staff_id 记录店主账号，单边绑定）
-- @param phone string 门店账号手机号（全局唯一）
-- @param password string 门店账号密码（明文传入，argon2id 落库，不回传）
-- @param hotelName string 美团酒店名称（登录三要素之一，全局唯一；登录须传一致值）
-- @result 返回 {data={store={id,name,code,mt_hotel_name}, staff={id,phone}}}
local state = require("state")
local common = require("common")

local params = ctx.req("params") or {}

-- 首尾空格清理（手机号/酒店名称防误输入，粘贴常带空格；密码保持原样）
local function trim(s) return (tostring(s or ""):gsub("^%s+", ""):gsub("%s+$", "")) end

local phone = trim(params.phone)
local password = params.password
local hotelName = trim(params.hotelName)

if phone == "" or password == "" or hotelName == "" then
    ctx.json(400, {msg = "phone / password / hotelName 均不能为空"})
    return
end

-- 1. 手机号查重：已注册即报错
local phoneRes = state.orm().table({"staff"}).where({phone = phone}).first({}).exec("base")
if phoneRes.err == nil and type(phoneRes.res) == "table" and next(phoneRes.res) ~= nil then
    ctx.json(400, {msg = "该手机号已注册"})
    return
end

-- 2. 美团酒店名称查重：已被其他门店占用即报错
local hotelRes = state.orm().table({"stores"}).where({mt_hotel_name = hotelName}).first({}).exec("base")
if hotelRes.err == nil and type(hotelRes.res) == "table" and next(hotelRes.res) ~= nil then
    ctx.json(400, {msg = "该美团酒店名称已绑定其他门店"})
    return
end

-- 3. 密码哈希（argon2id）
local hash, err = state.password_encode(password)
if hash == false or hash == nil then
    ctx.json(500, {msg = "密码加密失败: " .. tostring(err)})
    return
end

-- 4. 新建门店（code 随机生成，撞唯一约束则重试）
local store
for _ = 1, 3 do
    local code = "s" .. common.short_token()
    local dup = state.orm().table({"stores"}).where({code = code}).first({}).exec("base", false)
    if dup.err == nil and (dup.res == nil or next(dup.res) == nil) then
        local created = state.orm().table({"stores"}).create({
            name = hotelName,
            code = code,
            mt_hotel_name = hotelName
        }).exec("base")
        if created.err == nil then
            store = created.res
            break
        end
    end
end
if store == nil then
    ctx.json(500, {msg = "门店创建失败"})
    return
end

-- 5. 新建门店账号（店主，manager；staff 表不存 store_id，归属由 stores.staff_id 表达）
local staffRes = state.orm().table({"staff"}).create({
    phone = phone,
    nickname = "店长",
    role = "manager",
    password_hash = hash
}).exec("base")
if staffRes.err ~= nil then
    ctx.json(500, {msg = "门店账号创建失败: " .. tostring(staffRes.err)})
    return
end
local staff = staffRes.res

-- 6. 回写 stores.staff_id（门店 ↔ 店主账号）
local upd = state.orm().table({"stores"}).where({id = store.id}).update({
    staff_id = staff.id,
    updated_at = os.date("%Y-%m-%d %H:%M:%S")
}).exec("base")
if upd.err ~= nil then
    ctx.json(500, {msg = "门店账号关联失败: " .. tostring(upd.err)})
    return
end

ctx.json(200, {data = {
    store = {id = store.id, name = store.name, code = store.code, mt_hotel_name = hotelName},
    staff = {id = staff.id, phone = phone}
}})

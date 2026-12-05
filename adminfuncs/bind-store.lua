-- @desc 门店注册/绑定（superadmin 服务函数）：手机号 + 密码 + 美团酒店名称 开店
--       语义（多店绑定版）：
--       - 美团酒店名称已被任何门店占用 → 报错（重复绑定同一账号也报错）
--       - 手机号未注册 → 新建门店 + 新店主账号（stores.staff_id 回写店主）
--       - 手机号已注册 → 校验密码后，给该账号新建门店并挂绑（staff_stores）
--       登录：扩展三要素按酒店名称精确匹配；App 两要素默认第一个启用门店（可在绑定酒店间切换）
-- @param phone string 门店账号手机号（全局唯一）
-- @param password string 门店账号密码（明文传入，argon2id 落库，不回传；已有账号须传原密码）
-- @param hotelName string 美团酒店名称（全局唯一；扩展登录须传一致值）
-- @result 返回 {data={store={id,name,code,mt_hotel_name}, staff={id,phone,created}, stores=[绑定列表]}}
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

-- 1. 美团酒店名称查重：已被占用即报错（占用者是本账号 → 已绑定；否则 → 被其他门店占用）
local hotelRes = state.orm().table({"stores"}).where({mt_hotel_name = hotelName}).first({}).exec("base")
local existedStore
if hotelRes.err == nil and type(hotelRes.res) == "table" and next(hotelRes.res) ~= nil then
    existedStore = hotelRes.res[1] or hotelRes.res
end

-- 2. 手机号定位账号（可不存在 → 注册新账号）
local phoneRes = state.orm().table({"staff"}).where({phone = phone}).first({}).exec("base")
local staff
local staffCreated = false
if phoneRes.err == nil and type(phoneRes.res) == "table" and next(phoneRes.res) ~= nil then
    staff = phoneRes.res[1] or phoneRes.res
    -- 已有账号：必须密码正确才允许挂绑新门店
    if not state.password_check(password, staff.password_hash) then
        ctx.json(400, {msg = "该手机号已注册，密码不匹配"})
        return
    end
    if existedStore ~= nil then
        -- 名称被占用：判断占用者与本账号的关系
        local linked = state.orm().table({"staff_stores"})
            .where({staff_id = staff.id, store_id = existedStore.id})
            .first({}).exec("base")
        if linked.err == nil and next(linked.res) ~= nil then
            ctx.json(400, {msg = "该账号已绑定该门店"})
            return
        end
        ctx.json(400, {msg = "该美团酒店名称已绑定其他门店"})
        return
    end
else
    -- 新账号：与酒店名占用无关，直接走注册
    if existedStore ~= nil then
        ctx.json(400, {msg = "该美团酒店名称已绑定其他门店"})
        return
    end
    staffCreated = true
end

-- 3. 新账号密码哈希（argon2id）
local hash
if staffCreated then
    local herr
    hash, herr = state.password_encode(password)
    if hash == false or hash == nil then
        ctx.json(500, {msg = "密码加密失败: " .. tostring(herr)})
        return
    end
end

-- 4. 新建门店（code 随机生成，撞唯一约束则重试；店主 = 本账号）
local store
for _ = 1, 3 do
    local code = "s" .. common.short_token()
    local dup = state.orm().table({"stores"}).where({code = code}).first({}).exec("base", false)
    if dup.err == nil and (dup.res == nil or next(dup.res) == nil) then
        if staffCreated then
            -- 先建账号再建店（店主外键需要 staff.id）；新账号默认 7 天试用期
            local staffRes = state.orm().table({"staff"}).create({
                phone = phone,
                nickname = "店长",
                role = "manager",
                password_hash = hash,
                expires_at = os.date("%Y-%m-%d %H:%M:%S", os.time() + 7 * 86400)
            }).exec("base")
            if staffRes.err ~= nil then
                ctx.json(500, {msg = "门店账号创建失败: " .. tostring(staffRes.err)})
                return
            end
            staff = staffRes.res
        end
        local created = state.orm().table({"stores"}).create({
            name = hotelName,
            code = code,
            mt_hotel_name = hotelName,
            staff_id = staff.id
        }).exec("base")
        if created.err == nil then
            store = created.res
            break
        end
        -- 店创建失败且是新账号：回滚刚建的账号，避免悬挂无店账号
        if staffCreated then
            state.orm().table({"staff"}).delete({{id = staff.id}}).exec("base")
            staff = nil
        end
    end
end
if store == nil then
    ctx.json(500, {msg = "门店创建失败"})
    return
end

-- 5. 绑定关系：staff_stores + stores.staff_id（新店店主即本账号）
local linkRes = state.orm().table({"staff_stores"}).create({
    staff_id = staff.id,
    store_id = store.id
}).exec("base")
if linkRes.err ~= nil then
    ctx.json(500, {msg = "门店绑定失败: " .. tostring(linkRes.err)})
    return
end

-- 6. 返回绑定后的全量门店列表（供前端刷新）
local boundRes = state.orm().table({"stores"})
    .where({"id IN (SELECT store_id FROM staff_stores WHERE staff_id = ?)", staff.id})
    .find({}).exec("base")
local all = boundRes.res or {}
table.sort(all, function(a, b) return tonumber(a.id) < tonumber(b.id) end)
local briefs = {}
for _, s in ipairs(all) do
    table.insert(briefs, {id = s.id, name = s.name, code = s.code, status = s.status})
end

ctx.json(200, {data = {
    store = {id = store.id, name = store.name, code = store.code, mt_hotel_name = hotelName},
    staff = {id = staff.id, phone = phone, created = staffCreated},
    stores = briefs
}})

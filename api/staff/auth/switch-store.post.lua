-- 功能：POST /api/staff/auth/switch-store 切换当前生效门店（需登录，换签带新 store_id 的 JWT）
-- middlewares=jwt;audit
-- request=[
--   {"name": "json@storeId", "type": "number", "required": true}
-- ]
-- description=校验该账号绑定目标门店后，换签 accessToken/refreshToken（claims.user.store_id 指向新门店）；
--             前端拿到新 token 后保存会话并刷新数据
-- tags=staff

local common = require("common").bind(ctx, json)

local user = common.user()
if user == nil then
    ctx.json(401, {msg = "请先登录"})
    return
end

local body = common.body(ctx, json)
local storeId = tonumber(body.storeId)
if storeId == nil then
    ctx.json(400, {msg = "storeId 必填"})
    return
end

-- 必须是本账号绑定的门店
local linkRes = state.orm().table({"staff_stores"})
    .where({staff_id = user.id, store_id = storeId})
    .first({}).exec("base")
if linkRes.err ~= nil or next(linkRes.res) == nil then
    ctx.json(403, {msg = "该账号未绑定此门店"})
    return
end

local storeRes = state.orm().table({"stores"}).where({id = storeId}).first({}).exec("base")
if storeRes.err ~= nil or next(storeRes.res) == nil then
    ctx.json(400, {msg = "门店不存在"})
    return
end
local store = storeRes.res[1] or storeRes.res
if store.status ~= "active" then
    ctx.json(403, {msg = "门店已停用，请联系平台"})
    return
end

local tokenData, err = ctx.middleware("jwt", "token", {
    user = {
        id = user.id,
        sub = user.id,
        nickname = user.nickname,
        role = user.role,
        store_id = store.id,            -- ★ 切换租户身份
        store_name = store.name
    }
})
if err ~= nil or tokenData == nil then
    ctx.json(400, {msg = "切换失败，请重试"})
    return
end

-- 账号有效期透传（前端守卫用）
local staffRes = state.orm().table({"staff"}).where({id = user.id}).first({}).exec("base")
local expiresAt = nil
if staffRes.err == nil and next(staffRes.res or {}) ~= nil then
    local s = staffRes.res[1] or staffRes.res
    expiresAt = s.expires_at
end

ctx.json(200, {
    msg = "切换成功",
    accessToken = tokenData.token,
    refreshToken = tokenData.refreshToken,
    accountExpiresAt = expiresAt,
    store = {id = store.id, name = store.name, code = store.code, mtHotelName = store.mt_hotel_name}
})

-- 功能：GET /api/staff/auth/profile 当前登录账号与门店信息（需登录）
-- middlewares=jwt;tenant;audit
-- description=当前登录员工信息 + 所属门店信息
-- tags=staff

local common = require("common").bind(ctx, json)

local user = common.user()
if user == nil then
    ctx.json(401, {msg = "请先登录"})
    return
end

-- 账号有效期（NULL=永久）
local staffRes = state.orm().table({"staff"}).where({id = user.id}).first({}).exec("base")
local expiresAt = nil
if staffRes.err == nil and next(staffRes.res or {}) ~= nil then
    local s = staffRes.res[1] or staffRes.res
    expiresAt = s.expires_at
end

local storeRes = state.orm().table({"stores"}).where({id = user.store_id}).first({}).exec("base")
local store = nil
if storeRes.err == nil and next(storeRes.res) ~= nil then
    local s = storeRes.res[1] or storeRes.res
    store = {id = s.id, name = s.name, code = s.code, status = s.status}
end

ctx.json(200, {
    msg = "查询成功",
    data = {
        staff = {id = user.id, nickname = user.nickname, role = user.role},
        accountExpiresAt = expiresAt,
        store = store
    }
})

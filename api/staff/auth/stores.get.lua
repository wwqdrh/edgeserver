-- 功能：GET /api/staff/auth/stores 当前账号绑定的酒店列表（需登录，账号级接口不走门店租户）
-- middlewares=jwt;audit
-- description=返回当前账号（claims.user.id）绑定的全部门店（右上角切换酒店数据源），含当前生效门店标记
-- tags=staff

local common = require("common").bind(ctx, json)

local user = common.user()
if user == nil then
    ctx.json(401, {msg = "请先登录"})
    return
end

local boundRes = state.orm().table({"stores"})
    .where({"id IN (SELECT store_id FROM staff_stores WHERE staff_id = ?)", user.id})
    .find({}).exec("base")
if boundRes.err ~= nil then
    ctx.json(500, {msg = "门店查询失败"})
    return
end

local all = boundRes.res or {}
table.sort(all, function(a, b) return tonumber(a.id) < tonumber(b.id) end)
local stores = {}
for _, s in ipairs(all) do
    table.insert(stores, {
        id = s.id,
        name = s.name,
        code = s.code,
        status = s.status,
        current = user.store_id ~= nil and tonumber(user.store_id) == tonumber(s.id)
    })
end

ctx.json(200, {msg = "查询成功", data = {stores = stores}})

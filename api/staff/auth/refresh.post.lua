-- 功能：POST /api/staff/auth/refresh 用 refreshToken 换新 accessToken（免鉴权）
-- middlewares=audit
--       refreshToken 已落盘 runtime/ 目录，服务重启后仍有效
-- request=[
--   {"name": "json@refreshToken", "type": "string", "required": true}
-- ]
-- description=刷新 accessToken；refreshToken 失效时前端应退回登录页
-- tags=staff

local common = require("common").bind(ctx, json)
local arg = common.arg

local refreshToken = arg("refreshToken")
if refreshToken == nil or refreshToken == "" then
    ctx.json(400, {msg = "refreshToken 必填"})
    return
end

local tokenData, err = ctx.middleware("jwt", "refresh", {refreshToken = refreshToken})
if err ~= nil or tokenData == nil or tokenData.token == nil then
    ctx.json(401, {msg = "登录已过期，请重新登录"})
    return
end
ctx.json(200, {msg = "刷新成功", accessToken = tokenData.token})

-- 功能：POST /api/staff/auth/logout 退出登录（吊销当前 accessToken + refreshToken）
-- middlewares=jwt;audit
-- request=[
--   {"name": "json@refreshToken", "type": "string"}
-- ]
-- description=退出登录；黑名单吊销当前 access token（登出即失效），并吊销 refreshToken 清除 cookie
-- tags=staff

local common = require("common").bind(ctx, json)
local arg = common.arg

-- ① 吊销当前 access token：从 claims 取 jti（blacklist 开启后签发的 token 自动带 jti）
local ok, claims = pcall(ctx.middleware, "jwt", "info")
if ok and claims and claims.jti then
    ctx.middleware("jwt", "bantoken", { jti = claims.jti })
end

-- ② 吊销 refreshToken（换取新 access token 的能力一并作废）
local refreshToken = arg("refreshToken")
if refreshToken ~= nil and refreshToken ~= "" then
    ctx.middleware("jwt", "revoke", {refreshToken = refreshToken})
end
ctx.json(200, {msg = "已退出登录"})

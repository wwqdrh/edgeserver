-- 功能：GET /api/verify/link/photo?token=xxx&side=front|back 顾客查看自己上传的身份证照片（免登录）
-- middlewares=iplimit@window,10000,maxcount,10;audit
-- request=[
--   {"name": "query@token", "type": "string", "required": true},
--   {"name": "query@side", "type": "string", "required": true, "validate": "oneof=front back"}
-- ]
-- description=仅限链接有效且照片存在；路径一律取自认证记录，不透传客户端路径参数
-- tags=verify

local common = require("common").bind(ctx, json)
local arg = common.arg
local token = arg("token")
local side = arg("side")
if token == nil or token == "" or (side ~= "front" and side ~= "back") then
    ctx.json(404, {msg = "无效的请求"})
    return
end

local res = state.orm().table({"order_verifications"}).where({link_token = token}).find({}).exec("base")
if res.err ~= nil or next(res.res) == nil then
    ctx.json(404, {msg = "链接无效或已失效"})
    return
end
local ver = res.res[1]
if ver.token_status ~= "active" then
    ctx.json(410, {msg = "链接已失效，请联系前台重新获取"})
    return
end
if common.expired(ver.expires_at) then
    ctx.json(410, {msg = "链接已过期，请联系前台重新获取"})
    return
end

local path = side == "front" and ver.id_front_path or ver.id_back_path
if path == nil or path == "" then
    ctx.json(404, {msg = "照片未上传"})
    return
end

ctx.sendfile(200, path)

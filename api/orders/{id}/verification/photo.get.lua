-- 功能：GET /api/orders/{id}/verification/photo?side=front|back 管理员查看顾客上传的身份证照片（sendfile 内联）
-- middlewares=jwt;tenant;audit
-- request=[
--   {"name": "query@side", "type": "string", "required": true, "validate": "oneof=front back"}
-- ]
-- description=输出认证照片：路径一律取自认证记录，不透传客户端路径参数
-- tags=order

local common = require("common").bind(ctx, json)
local arg = common.arg
local sid = common.store()
if sid == nil then return end
sid = tonumber(sid)

local id = tonumber(arg("id"))
local side = arg("side")
if id == nil or (side ~= "front" and side ~= "back") then
    ctx.json(400, {msg = "无效的参数"})
    return
end

local ver = state.orm().table({"order_verifications"}).where({store_id = sid, order_id = id}).find({}).exec("base")
if ver.err ~= nil or next(ver.res) == nil then
    ctx.json(404, {msg = "认证记录不存在"})
    return
end

local path = side == "front" and ver.res[1].id_front_path or ver.res[1].id_back_path
if path == nil or path == "" then
    ctx.json(404, {msg = "该面照片未上传"})
    return
end

ctx.sendfile(200, path)

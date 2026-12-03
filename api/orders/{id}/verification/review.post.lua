-- 功能：POST /api/orders/{id}/verification/review 审核顾客提交的身份认证（通过 / 驳回）
-- middlewares=jwt;tenant;audit
-- request=[
--   {"name": "json@status", "type": "string", "required": true, "validate": "oneof=approved rejected"},
--   {"name": "json@comment", "type": "string"}
-- ]
-- description=审核认证：仅对顾客已提交（submitted_at 非空）的记录生效
-- tags=order

local common = require("common").bind(ctx, json)
local arg = common.arg
local sid = common.store()
if sid == nil then return end
sid = tonumber(sid)

local id = tonumber(arg("id"))
if id == nil then
    ctx.json(400, {msg = "无效的订单ID"})
    return
end

local target = arg("status")
if target ~= "approved" and target ~= "rejected" then
    ctx.json(400, {msg = "无效的审核结果"})
    return
end

local user = common.user()
local comment = arg("comment") or ""

local ver = state.orm().table({"order_verifications"}).where({store_id = sid, order_id = id}).find({}).exec("base")
if ver.err ~= nil or next(ver.res) == nil then
    ctx.json(404, {msg = "该订单尚未签发认证链接"})
    return
end
local rec = ver.res[1]
if rec.submitted_at == nil or rec.submitted_at == "" then
    ctx.json(400, {msg = "顾客尚未提交认证信息"})
    return
end

local now = os.date("%Y-%m-%d %H:%M:%S")
local res = state.orm().table({"order_verifications"})
    .where({store_id = sid, order_id = id})
    .update({{
        review_status = target,
        review_comment = comment,
        reviewed_by = user and tonumber(user.id) or nil,
        reviewed_at = now,
        updated_at = now
    }})
    .exec("base")

if res.err ~= nil then
    ctx.json(500, {msg = "审核失败"})
    return
end

ctx.json(200, {msg = target == "approved" and "认证已通过" or "已驳回", data = {
    review_status = target,
    review_comment = comment,
    reviewed_at = now
}})

-- 功能：GET /api/orders/{id}/verification 查看订单的入住认证详情（含照片读取标识与链接状态）
-- middlewares=jwt;tenant;audit
-- request=[]
-- description=查看订单认证记录：顾客提交信息、审核状态、链接 token 与有效期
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

local order = state.orm().table({"orders"}).where({store_id = sid, id = id}).find({}).exec("base")
if order.err ~= nil or next(order.res) == nil then
    ctx.json(404, {msg = "订单不存在"})
    return
end

local res = state.orm().table({"order_verifications"}).where({store_id = sid, order_id = id}).find({}).exec("base")
if res.err ~= nil or next(res.res) == nil then
    ctx.json(200, {msg = "ok", data = json.null})
    return
end

local ver = res.res[1]
ctx.json(200, {msg = "ok", data = {
    order_id = id,
    guest_name = ver.guest_name,
    phone = ver.phone,
    id_card_no = ver.id_card_no,
    has_front = ver.id_front_path ~= nil and ver.id_front_path ~= "",
    has_back = ver.id_back_path ~= nil and ver.id_back_path ~= "",
    submitted_at = ver.submitted_at,
    review_status = ver.review_status,
    review_comment = ver.review_comment,
    reviewed_at = ver.reviewed_at,
    link_token = ver.link_token,
    token_status = ver.token_status,
    expires_at = ver.expires_at,
    url_path = "/v/" .. ver.link_token  -- 顾客页由服务端托管（SPA fallback → static/index.html）
}})

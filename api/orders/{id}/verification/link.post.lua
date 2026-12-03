-- 功能：POST /api/orders/{id}/verification/link 为订单签发/刷新入住认证临时链接（默认 72 小时有效）
-- middlewares=jwt;tenant;audit
-- request=[
--   {"name": "json@expire_hours", "type": "int", "default": 72}
-- ]
-- description=为订单签发顾客身份认证链接：每次调用生成新随机 token 并刷新有效期，旧链接即刻失效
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

local hours = tonumber(arg("expire_hours")) or 72
if hours < 1 or hours > 24 * 30 then
    ctx.json(400, {msg = "有效期须在 1 小时到 30 天之间"})
    return
end

-- 短链码：6 位无混淆字符（common.short_token，crypto/rand），
-- 公开查询接口挂 iplimit 限流防枚举。碰撞概率极低，仍做唯一性重试兜底
local token
for _ = 1, 3 do
    local cand = require("common").short_token()
    local dup = state.orm().table({"order_verifications"}).where({link_token = cand}).find({}).exec("base")
    if dup.err == nil and next(dup.res) == nil then
        token = cand
        break
    end
end
if token == nil then
    ctx.json(500, {msg = "链接签发失败，请重试"})
    return
end
local now = os.date("%Y-%m-%d %H:%M:%S")
local expires = os.date("%Y-%m-%d %H:%M:%S", os.time() + hours * 3600)

-- 一单一认证记录：重发链接 = 刷新 token 与有效期，旧链接即刻失效
local existing = state.orm().table({"order_verifications"}).where({store_id = sid, order_id = id}).find({}).exec("base")
local res
if existing.err == nil and next(existing.res) ~= nil then
    res = state.orm().table({"order_verifications"})
        .where({store_id = sid, order_id = id})
        .update({{link_token = token, token_status = "active", expires_at = expires, updated_at = now}})
        .exec("base")
else
    res = state.orm().table({"order_verifications"})
        .create({{
            store_id = sid,
            order_id = id,
            link_token = token,
            token_status = "active",
            expires_at = expires
        }})
        .exec("base")
end

if res.err ~= nil then
    ctx.json(500, {msg = "链接签发失败"})
    return
end

ctx.json(200, {msg = "签发成功", data = {
    link_token = token,
    -- 顾客页由服务端 edge 托管在 static 根（SPA fallback 承接 /v/<token>），与门店 App 无关
    url_path = "/v/" .. token,
    expires_at = expires,
    review_status = (existing.res[1] or {}).review_status or "pending",
    submitted_at = (existing.res[1] or {}).submitted_at or ""
}})

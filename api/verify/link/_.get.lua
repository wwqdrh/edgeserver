-- 功能：GET /api/verify/link?token=xxx 顾客凭认证链接查看订单摘要与认证状态（免登录）
-- middlewares=iplimit@window,10000,maxcount,10;audit
-- request=[
--   {"name": "query@token", "type": "string", "required": true}
-- ]
-- description=顾客认证页首屏：订单摘要（订单号/房间/日期）+ 已提交信息 + 审核结果。不暴露门店内部字段
-- tags=verify

local common = require("common").bind(ctx, json)
local arg = common.arg
local token = arg("token")
if token == nil or token == "" then
    ctx.json(404, {msg = "链接无效"})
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

local order = state.orm().table({"orders"}).where({id = ver.order_id}).find({}).exec("base")
if order.err ~= nil or next(order.res) == nil then
    ctx.json(404, {msg = "订单不存在"})
    return
end
local ord = order.res[1]

-- 房号（同门店内查询，仅取展示字段）
local roomNo = ""
local room = state.orm().table({"rooms"}).where({id = ord.room_id}).find({}).exec("base")
if room.err == nil and next(room.res) ~= nil then
    roomNo = room.res[1].room_number or ""
end

ctx.json(200, {msg = "ok", data = {
    order_no = ord.order_no,
    room_number = roomNo,
    guest_name = ord.guest_name,
    check_in_date = ord.check_in_date,
    check_out_date = ord.check_out_date,
    -- 顾客已提交的信息（用于回显/修改）
    submitted = ver.submitted_at ~= nil and ver.submitted_at ~= "",
    guest = {
        name = ver.guest_name,
        phone = ver.phone,
        id_card_no = ver.id_card_no,
        has_front = ver.id_front_path ~= nil and ver.id_front_path ~= "",
        has_back = ver.id_back_path ~= nil and ver.id_back_path ~= ""
    },
    review_status = ver.review_status,
    review_comment = ver.review_comment,
    expires_at = ver.expires_at
}})

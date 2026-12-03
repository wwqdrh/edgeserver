-- 功能：POST /api/verify/link 顾客凭认证链接提交身份认证信息与身份证正反面照片（免登录，multipart）
-- middlewares=iplimit@window,10000,maxcount,10;audit
-- request=[
--   {"name": "form@token", "type": "string", "required": true},
--   {"name": "form@guest_name", "type": "string", "required": true},
--   {"name": "form@phone", "type": "string"},
--   {"name": "form@id_card_no", "type": "string", "required": true},
--   {"name": "form@id_front", "type": "file", "required": true},
--   {"name": "form@id_back", "type": "file", "required": true}
-- ]
-- description=顾客提交认证：照片随机重命名落盘私有目录（路径不入静态服务）；已审核通过的记录锁定不可再改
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
if ver.review_status == "approved" then
    ctx.json(400, {msg = "认证已通过，无需重复提交"})
    return
end

local guestName = arg("guest_name")
local idCardNo = arg("id_card_no")
if guestName == nil or guestName == "" or idCardNo == nil or idCardNo == "" then
    ctx.json(400, {msg = "请填写姓名和身份证号"})
    return
end

-- 仅接受图片类型
local imgExts = {[".jpg"] = true, [".jpeg"] = true, [".png"] = true, [".webp"] = true}

-- ⚠️ 框架 file 参数的 metatable 共享且每次 ctx.req 重绑：
-- 同一请求内多个 file 参数必须「严格按序」操作——完成第一个 file 的全部方法调用
-- （type/save/path）后才能取第二个，否则前者方法会解析到后者实例（照片互相覆盖）
local front = arg("id_front")
if front == nil then
    ctx.json(400, {msg = "请上传身份证人像面照片"})
    return
end
local frontType = string.lower(front:type() or "")
if not imgExts[frontType] then
    ctx.json(400, {msg = "身份证人像面仅支持 jpg/png/webp 图片"})
    return
end

-- 落盘私有目录（不进静态服务）：private/uploads/store<sid>/order<oid>/
local dir = "./private/uploads/store" .. tostring(ver.store_id) .. "/order" .. tostring(ver.order_id)
local errF = front:save(dir)
if errF ~= nil then
    ctx.json(500, {msg = "人像面照片保存失败"})
    return
end
local frontPath = front:path()   -- 必须在取 back 之前完成

local back = arg("id_back")
if back == nil then
    ctx.json(400, {msg = "请上传身份证国徽面照片"})
    return
end
local backType = string.lower(back:type() or "")
if not imgExts[backType] then
    ctx.json(400, {msg = "身份证国徽面仅支持 jpg/png/webp 图片"})
    return
end
local errB = back:save(dir)
if errB ~= nil then
    ctx.json(500, {msg = "国徽面照片保存失败"})
    return
end
local backPath = back:path()

local now = os.date("%Y-%m-%d %H:%M:%S")
local upd = state.orm().table({"order_verifications"})
    .where({id = ver.id})
    .update({{
        guest_name = guestName,
        phone = arg("phone") or "",
        id_card_no = idCardNo,
        id_front_path = frontPath,
        id_back_path = backPath,
        submitted_at = now,
        -- 驳回后重新提交 → 回到待审核；pending 保持 pending
        review_status = ver.review_status == "rejected" and "pending" or ver.review_status,
        review_comment = ver.review_status == "rejected" and "" or ver.review_comment,
        updated_at = now
    }})
    .exec("base")

if upd.err ~= nil then
    ctx.json(500, {msg = "提交失败，请重试"})
    return
end

ctx.json(200, {msg = "提交成功，请等待前台确认", data = {submitted_at = now, review_status = ver.review_status == "rejected" and "pending" or ver.review_status}})

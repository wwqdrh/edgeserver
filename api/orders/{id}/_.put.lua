-- 功能：PUT /api/orders/{id} 编辑本门店订单（仅 guest_name/phone/remark/source/amount/deposit）
-- middlewares=jwt;tenant;audit
-- request=[
--   {"name": "json@guest_name", "type": "string"},
--   {"name": "json@phone", "type": "string"},
--   {"name": "json@remark", "type": "string"},
--   {"name": "json@source", "type": "string"},
--   {"name": "json@amount", "type": "number"},
--   {"name": "json@deposit", "type": "number"}
-- ]
-- description=编辑本门店订单客人信息/来源/金额/押金/备注（部分更新）
-- tags=order

local common = require("common").bind(ctx, json)
local arg = common.arg
local sid = common.store()
if sid == nil then return end
sid = tonumber(sid)

local id = tonumber(arg("id"))
local row = state.orm().table({"orders"}).where({store_id = sid, id = id}).find({}).exec("base")
if row.err ~= nil or next(row.res) == nil then
    ctx.json(400, {msg = "订单不存在"})
    return
end

local patch = {}
if (arg("guest_name") ~= nil) then patch.guest_name = arg("guest_name") end
if (arg("phone") ~= nil) then patch.phone = arg("phone") or "" end
if (arg("remark") ~= nil) then patch.remark = arg("remark") or "" end
if (arg("source") ~= nil) then patch.source = arg("source") or "walk_in" end
if (arg("amount") ~= nil) then patch.amount = tonumber(arg("amount")) or 0 end
if (arg("deposit") ~= nil) then patch.deposit = tonumber(arg("deposit")) or 0 end

if next(patch) == nil then
    ctx.json(200, {msg = "未修改任何字段", data = row.res[1]})
    return
end
patch.updated_at = os.date("%Y-%m-%d %H:%M:%S")

local res = state.orm()
    .table({"orders"})
    .where({store_id = sid, id = id})
    .update({patch})
    .exec("base")

if res.err ~= nil and res.err ~= "未更新任何记录" then
    ctx.json(400, {msg = "订单更新失败"})
    return
end

local fresh = state.orm().table({"orders"}).where({store_id = sid, id = id}).find({}).exec("base")
ctx.json(200, {msg = "订单更新成功", data = fresh.res[1]})

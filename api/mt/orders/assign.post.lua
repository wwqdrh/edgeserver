-- 功能：POST /api/mt/orders/assign 美团订单自动分房（按房型 + 当前空房推算分配，防超卖）
-- middlewares=jwt;tenant;audit
-- request=[
--   {"name": "json@orderId", "type": "string"},
--   {"name": "json@all", "type": "bool"}
-- ]
-- description=自动分房：清洗美团房型名匹配本地房型，按当前空房空床推算分配并写入占用订单；
--   已分配的单只同步状态，美团取消时联动取消占用并释放房间；分配前逐单元做时段冲突校验
-- tags=mt-sync

local common = require("common").bind(ctx, json)
local mtassign = require("mtassign")
local sid = common.store()
if sid == nil then return end
sid = tonumber(sid)

local arg = common.arg
local orderId = arg("orderId")
local orderIds = arg("orderIds")
local all = arg("all")

-- 组装待处理的美团订单行
local rows = {}
if orderId ~= nil and tostring(orderId) ~= "" then
    local res = state.orm().table({"mt_orders"})
        .where({store_id = sid, ext_order_id = tostring(orderId)}).first({}).exec("base", false)
    if res.err ~= nil or type(res.res) ~= "table" or next(res.res) == nil then
        ctx.json(404, {msg = "美团订单不存在：" .. tostring(orderId)})
        return
    end
    rows[1] = res.res[1] or res.res
elseif type(orderIds) == "table" and next(orderIds) ~= nil then
    for _, id in ipairs(orderIds) do
        id = tostring(id or "")
        if id ~= "" then
            local res = state.orm().table({"mt_orders"})
                .where({store_id = sid, ext_order_id = id}).first({}).exec("base", false)
            if res.err == nil and type(res.res) == "table" and next(res.res) ~= nil then
                rows[#rows + 1] = res.res[1] or res.res
            end
        end
    end
    if next(rows) == nil then
        ctx.json(404, {msg = "指定的美团订单均不存在"})
        return
    end
elseif all then
    local res = state.orm().table({"mt_orders"})
        .where({store_id = sid})
        .order("check_in ASC, id ASC")
        .limit(2000).find({}).exec("base", false)
    if res.err ~= nil then
        ctx.json(500, {msg = "订单查询失败"})
        return
    end
    rows = res.res or {}
else
    ctx.json(400, {msg = "请传 orderId / orderIds / all 之一"})
    return
end

local stat = mtassign.assignMany(rows, sid, state.orm(), json)

ctx.json(200, {
    msg = string.format("分房完成：新建占用 %d，状态同步 %d，取消释放 %d，跳过 %d，失败 %d",
        stat.assigned, stat.updated, stat.cancelled, stat.skipped, stat.failed),
    data = stat
})

-- 功能：GET /api/settings 本门店营业设置（入住/退房时间，无记录返回默认 12:00/14:00）
-- middlewares=jwt;tenant
-- request=[]
-- description=读取门店设置：checkin_time/checkout_time（HH:mm），自动状态流转的时间基准
-- tags=settings

local common = require("common").bind(ctx, json)
local sid = common.store()
if sid == nil then return end
sid = tonumber(sid)

local autostatus = require("autostatus")
local ci, co = autostatus.settings(sid)
ctx.json(200, {msg = "查询成功", data = { checkin_time = ci, checkout_time = co }})

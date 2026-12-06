-- 功能：PUT /api/settings 更新本门店营业设置（入住/退房时间，HH:mm 校验，upsert）
-- middlewares=jwt;tenant;audit
-- request=[
--   {"name": "json@checkin_time", "type": "string"},
--   {"name": "json@checkout_time", "type": "string"}
-- ]
-- description=更新门店入住/退房时间基准（自动状态流转用），两字段可选传，格式 HH:mm 在 Lua 内校验，upsert 单行
-- tags=settings

local common = require("common").bind(ctx, json)
local arg = common.arg
local sid = common.store()
if sid == nil then return end
sid = tonumber(sid)

local autostatus = require("autostatus")
local ci, co = autostatus.settings(sid)

local function validHM(s) return type(s) == "string" and s:match("^(%d%d):(%d%d)$") ~= nil
    and s:sub(1, 2) <= "23" and s:sub(4) <= "59" end

local newCi = arg("checkin_time")
local newCo = arg("checkout_time")
if newCi ~= nil and newCi ~= "" and not validHM(newCi) then
    ctx.json(400, {msg = "入住时间格式应为 HH:mm（如 12:00）"})
    return
end
if newCo ~= nil and newCo ~= "" and not validHM(newCo) then
    ctx.json(400, {msg = "退房时间格式应为 HH:mm（如 14:00）"})
    return
end

local row = {
    checkin_time = (newCi ~= nil and newCi ~= "") and newCi or ci,
    checkout_time = (newCo ~= nil and newCo ~= "") and newCo or co
}

local now = os.date("%Y-%m-%d %H:%M:%S")
local existed = state.orm().table({"store_settings"}).where({store_id = sid}).first({}).exec("base")
local hasRow = existed.err == nil and type(existed.res) == "table" and next(existed.res) ~= nil

local res
if hasRow then
    res = state.orm().table({"store_settings"})
        .where({store_id = sid})
        .update({{checkin_time = row.checkin_time, checkout_time = row.checkout_time, updated_at = now}})
        .exec("base")
else
    res = state.orm().table({"store_settings"}).create({
        store_id = sid,
        checkin_time = row.checkin_time,
        checkout_time = row.checkout_time,
        updated_at = now
    }).exec("base")
end
if res.err ~= nil then
    ctx.json(400, {msg = "设置保存失败", detail = tostring(res.err)})
    return
end
ctx.json(200, {msg = "设置已保存", data = row})

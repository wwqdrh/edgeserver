-- @desc 生成激活码（superadmin 服务函数）：POST /superadmin/func/gen-license/run
--       激活码模型：码自带 months 时长（月），门店账号试用到期后在待激活页兑换，
--       staff.expires_at = max(now, 原到期) + months 月，码一次性消费。
-- @param months number  兑换时长（月），默认 1，支持小数（如 0.5 = 半个月）
-- @param count  number  批量生成个数，默认 1，上限 50
-- @param note   string  备注（发给谁/渠道等，可选）
-- @result {data={codes=[{code,months,note}], count=n}}
local common = require("common")

-- 参数兼容两种形态：标准调用 {"params": {...}}（superadmin UI/curl）；
-- 测试框架无法传嵌套 map，平铺顶层 {"months":1,...} 也接受（params 缺失时回退）
local function pick(key)
    local params = ctx.req("params")
    if type(params) == "table" then
        local v = params[key]
        if v ~= nil then return v end
    end
    local v = ctx.req(key)
    if v == "MAGIC_NOMODELFIELD" or v == "NOVALUE" then return nil end
    return v
end

local months = tonumber(pick("months")) or 1
if months <= 0 then
    ctx.json(400, {msg = "months 必须为正数（兑换时长，单位月）"})
    return
end

local count = math.floor(tonumber(pick("count")) or 1)
if count < 1 then count = 1 end
if count > 50 then count = 50 end

local note = tostring(pick("note") or "")

-- 激活码字符集：去除 0/1/I/O/L 等易混淆字符，4 位一组共 3 组（47^12 空间足够）
local ALPHABET = "23456789ABCDEFGHJKLMNPQRSTUVWXYZ"
local function rand_group(n)
    local out = {}
    for _ = 1, n do
        local i = math.random(#ALPHABET)
        out[#out + 1] = ALPHABET:sub(i, i)
    end
    return table.concat(out)
end

local function gen_code()
    -- 重试 5 次防 UNIQUE 冲突（概率极低）
    for _ = 1, 5 do
        local code = rand_group(4) .. "-" .. rand_group(4) .. "-" .. rand_group(4)
        local dup = state.orm().table({"activation_codes"}).where({code = code}).first({}).exec("base", false)
        if not (dup.err == nil and next(dup.res or {}) ~= nil) then
            return code
        end
    end
    return nil
end

local codes = {}
for _ = 1, count do
    local code = gen_code()
    if code == nil then
        ctx.json(500, {msg = "激活码生成冲突，请重试"})
        return
    end
    local created = state.orm().table({"activation_codes"})
        .create({code = code, months = months, note = note, status = "unused"})
        .exec("base")
    if created.err ~= nil then
        ctx.json(500, {msg = "激活码写入失败"})
        return
    end
    table.insert(codes, {code = code, months = months, note = note})
end

ctx.json(200, {data = {codes = codes, count = #codes}})

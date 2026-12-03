-- common.lua — 接口共享模块（api/lib/，接口内 require("common") 加载）
-- 收敛三类公共逻辑：ctx.req 哨兵归一化、门店登录态断言、原始 body 读取
--
-- ⚠️ 重要：ctx 与 json 都是接口 chunk 的 local 变量（生成代码 local ctx = require("context")），
-- 模块内无法通过全局访问，必须由接口显式传入。标准用法：
--   local common = require("common").bind(ctx, json)
--   local arg = common.arg
--   local sid = common.store()          -- 未登录时已响应 401 并返回 nil
--   if sid == nil then return end
-- 模块无状态：bind 每次 attach 当前请求上下文，不保存请求级数据

local M = {}

local osx = require("osx")

-- ctx.req 哨兵归一化：对未传/未声明字段返回哨兵 "MAGIC_NOMODELFIELD"（非 nil），
-- 直接 == nil 判空会失效。统一用 arg 取参。
function M.arg(c, name)
    local v = c.req(name)
    if v == "MAGIC_NOMODELFIELD" or v == "NOVALUE" then return nil end
    return v
end

-- 门店登录态断言：tenant 中间件未注入（未登录/未挂中间件）时返回 nil 并已响应 401
function M.store(c)
    local sid = c.store_id()
    if sid == nil or sid == "" then
        c.json(401, {msg = "请先登录"})
        return nil
    end
    return sid
end

-- 当前登录用户（claims.user），未登录返回 nil
function M.user(c)
    local ok, claims = pcall(c.middleware, "jwt", "info")
    if not ok or claims == nil or claims.user == nil then return nil end
    return claims.user
end

-- 原始 body 读取（ctx.req 对部分嵌套/中文键不可靠，统一走 ctx.data）
-- 返回 table；非 JSON 时返回空表
function M.body(c, jsonlib)
    local body = c.data()
    if type(body) == "string" then
        local ok, d = pcall(jsonlib.decode, body)
        body = ok and d or {}
    end
    if type(body) ~= "table" then body = {} end
    return body
end

-- 过期判定：兼容两种 DATETIME 读回表示——
-- ① sqlite 驱动读回 unix 时间戳（数值）② "YYYY-MM-DD HH:MM:SS" 字符串（直写值）
-- 字符串与数值直接比较会抛 "compare number with string"，必须归一
function M.expired(v)
    if v == nil or v == "" then return false end
    local n = tonumber(v)
    if n ~= nil then return n < os.time() end
    return v < os.date("%Y-%m-%d %H:%M:%S")
end

-- 6 位顾客短链码：crypto/rand 字节映射到 57 字符无混淆字母表（去除 0/1/I/O/l）
-- 空间 57^6 ≈ 340 亿；公开查询接口须配合 iplimit 限流防暴力枚举
local SHORT_ALPHABET = "23456789ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz"
function M.short_token()
    local hex = osx.rand_token(6) -- 6 字节 → 12 hex 字符
    local out = {}
    for i = 1, 6 do
        local b = tonumber(hex:sub(i * 2 - 1, i * 2), 16)
        out[i] = SHORT_ALPHABET:sub(b % #SHORT_ALPHABET + 1, b % #SHORT_ALPHABET + 1)
    end
    return table.concat(out)
end

-- 绑定当前请求上下文，返回带 arg/store/user/body/expired 的便捷表
function M.bind(c, jsonlib)
    return {
        arg = function(name) return M.arg(c, name) end,
        store = function() return M.store(c) end,
        user = function() return M.user(c) end,
        body = function() return M.body(c, jsonlib) end,
        expired = function(v) return M.expired(v) end
    }
end

return M

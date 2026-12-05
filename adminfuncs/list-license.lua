-- @desc 激活码列表查询（superadmin 服务函数）：POST /superadmin/func/list-license/run
-- @param code    string 按激活码精确过滤（可选，忽略大小写）
-- @param status  string 按状态过滤：unused / used / disabled（可选）
-- @result {data={codes=[{id,code,months,status,note,used_by_staff_id,used_at,created_at}], total=n}}
-- 参数兼容两种形态：{"params": {...}}（superadmin UI/curl）或顶层平铺（测试框架无法传嵌套 map）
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

local function trim(s) return (tostring(s or ""):gsub("^%s+", ""):gsub("%s+$", "")) end

local code = trim(pick("code")):upper()
local status = trim(pick("status"))

local cond = {}
if code ~= "" then cond.code = code end
if status ~= "" then cond.status = status end

local res = state.orm().table({"activation_codes"}).where(cond).find({}).exec("base", false)
if res.err ~= nil then
    ctx.json(500, {msg = "激活码查询失败"})
    return
end

-- 显式排序（ORM order 与 where 组合不可靠）：新码在前
local rows = res.res or {}
table.sort(rows, function(a, b) return tonumber(a.id) > tonumber(b.id) end)

local codes = {}
for _, r in ipairs(rows) do
    table.insert(codes, {
        id = r.id,
        code = r.code,
        months = tonumber(r.months),
        status = r.status,
        note = r.note or "",
        used_by_staff_id = r.used_by_staff_id,
        used_at = r.used_at,
        created_at = r.created_at
    })
end

ctx.json(200, {data = {codes = codes, total = #codes}})

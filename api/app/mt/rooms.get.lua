-- 功能：GET /api/app/mt/rooms 房价房量日历查询（app 端）
-- middlewares=jwt;tenant;audit
-- request=[
--   {"name": "query@from", "type": "string", "default": ""},
--   {"name": "query@to", "type": "string", "default": ""}
-- ]
-- description=按日期范围（YYYY-MM-DD，缺省今天起 7 天）返回本店房型、每日房量与产品价格，供 app 日历页渲染
-- tags=mt-sync

local common = require("common").bind(ctx, json)
local sid = common.store()
if sid == nil then return end
sid = tonumber(sid)

-- 日期范围：缺省今天起 7 天；格式校验 YYYY-MM-DD
local from = common.arg("from")
local to = common.arg("to")
if from == nil or not from:match("^%d%d%d%d%-%d%d%-%d%d$") then
    from = os.date("%Y-%m-%d")
end
if to == nil or not to:match("^%d%d%d%d%-%d%d%-%d%d$") then
    to = os.date("%Y-%m-%d", os.time() + 6 * 86400)
end

-- 1. 本店房型（软删除自动过滤）
local roomsRes = state.orm().table({"mt_room_types"})
    .where({store_id = sid})
    .order("id ASC")
    .find({}).exec("base")
if roomsRes.err ~= nil then
    ctx.json(500, {msg = "房型查询失败"})
    return
end

-- 2. 范围内每日房量（按房型分组）
local dailyRes = state.orm().table({"mt_room_daily"})
    .where({store_id = sid, date = {op = "between", value = {from, to}}})
    .order("date ASC")
    .find({}).exec("base")
local dailyByRoom = {}
if dailyRes.err == nil then
    for _, d in ipairs(dailyRes.res or {}) do
        dailyByRoom[d.room_type_id] = dailyByRoom[d.room_type_id] or {}
        table.insert(dailyByRoom[d.room_type_id], {
            date = d.date,
            remain = d.remain,      -- 剩余房间
            reserve = d.reserve,    -- 剩余预留房间
            sold = d.sold,          -- 已售房间
            raw = d.raw,
            open = d.open
        })
    end
end

-- 3. 本店产品（含每日价格）
local goodsRes = state.orm().table({"mt_goods"})
    .where({store_id = sid})
    .order("id ASC")
    .find({}).exec("base")
local goodsByRoom = {}
local goodsRow = {}
if goodsRes.err == nil then
    for _, g in ipairs(goodsRes.res or {}) do
        local tags = {}
        local ok, decoded = pcall(json.decode, g.tags or "[]")
        if ok and type(decoded) == "table" then tags = decoded end
        goodsRow[g.id] = {
            id = g.id,
            goodsId = g.ext_goods_id,
            name = g.name,
            tags = tags,
            priceType = g.price_type,
            daily = {}
        }
        goodsByRoom[g.room_type_id] = goodsByRoom[g.room_type_id] or {}
        table.insert(goodsByRoom[g.room_type_id], goodsRow[g.id])
    end
end

local priceRes = state.orm().table({"mt_goods_daily"})
    .where({store_id = sid, date = {op = "between", value = {from, to}}})
    .order("date ASC")
    .find({}).exec("base")
if priceRes.err == nil then
    for _, p in ipairs(priceRes.res or {}) do
        local row = goodsRow[p.goods_id]
        if row then
            -- 金额字符串化（货币 API 惯例，避免浮点精度/比较问题）
            local priceStr = nil
            if p.price ~= nil then priceStr = tostring(p.price) end
            table.insert(row.daily, {date = p.date, price = priceStr})
        end
    end
end

-- 4. 组装
local rooms = {}
for _, r in ipairs(roomsRes.res or {}) do
    table.insert(rooms, {
        id = r.id,
        name = r.name,
        fullName = r.full_name or "",
        extRoomId = r.ext_room_id or "",
        daily = dailyByRoom[r.id] or {},
        goods = goodsByRoom[r.id] or {}
    })
end

ctx.json(200, {
    from = from,
    to = to,
    rooms = rooms
})

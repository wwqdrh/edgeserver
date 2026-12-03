-- 功能：POST /api/ext/rooms/sync 扩展批量上报房态快照（门店账号 JWT 鉴权）
-- middlewares=jwt;tenant;audit
--       鉴权与 app 完全一致：扩展用门店账号密码登录（/api/staff/auth/login），
--       带 storeapp: <accessToken> 头；tenant 中间件按 claims.user.store_id 注入门店
--       （配对码/设备凭证方案已废弃，迁移 v8 删除 pair_codes 表）
--       body 由 common.body() 读原始 JSON（嵌套数组经 ctx.req 声明不可靠）：
--       { rooms: [ { name, fullName?, extRoomId?, daily: [{date, raw, remain?, reserve?, sold?, open?}],
--                   goods: [ {goodsId, name?, tags?, priceType?, daily: [{date, price?}]} ] } ] }
-- description=按「门店+房型名 / 门店+美团产品id / 门店+内部id+日期」幂等 upsert，重复上报安全
-- tags=mt-sync

local common = require("common").bind(ctx, json)
local sid = common.store()                  -- jwt;tenant 注入 store_id，未登录已响应 401
if sid == nil then return end
sid = tonumber(sid)

local body = common.body(ctx, json)
local rooms = body.rooms
-- 测试框架传嵌套数组时是 JSON 字符串；扩展实际请求是真数组，两种都兼容
if type(rooms) == "string" then
    local ok, decoded = pcall(json.decode, rooms)
    rooms = ok and decoded or nil
end
if type(rooms) ~= "table" or #rooms == 0 then
    ctx.json(400, {msg = "rooms 数组必填"})
    return
end

-- 归一日期：YYYY-MM-DD 原样；MM-DD 补当前年（扩展端应传完整日期，此处兜底）
local function normDate(d)
    d = tostring(d or "")
    if d:match("^%d%d%d%d%-") then return d end
    local m, day = d:match("^(%d%d)-(%d%d)$")
    if m then return os.date("%Y") .. "-" .. m .. "-" .. day end
    return nil
end

local function toint(v)
    if v == nil or v == "" then return nil end
    return tonumber(v)
end

-- 拆「剩余房间/剩余预留房间/已售房间」三元组（美团 EBK 实测语义，raw 永远保留原始串）
local function parseTriple(raw)
    if raw == nil or raw == "" then return nil end
    local a, b, c = tostring(raw):match("^(%d+)/(%d+)/(%d+)$")
    if not a then return nil end
    return { remain = tonumber(a), reserve = tonumber(b), sold = tonumber(c) }
end

local stat = { rooms = 0, daily = 0, goods = 0, prices = 0, skipped = 0, applied = 0 }

-- 覆盖系统房型用的收集表：{ {id=mt_room_types.id, name=显示名, price=最新底价} }
local applyList = {}

for _, room in ipairs(rooms) do
    if type(room) ~= "table" or room.name == nil or room.name == "" then
        stat.skipped = stat.skipped + 1
    else
        local name = tostring(room.name)
        -- 1. 房型：find → update / create（数量个位数，循环开销可忽略）
        --    ⚠️ first() 的 res.res 是数组：查不到为空表，命中为单元素数组
        local found = state.orm().table({"mt_room_types"})
            .where({store_id = sid, name = name}).first({}).exec("base", false)
        local roomId
        if found.err == nil and type(found.res) == "table" and next(found.res) ~= nil then
            local row = found.res[1] or found.res
            roomId = row.id
            state.orm().table({"mt_room_types"})
                .where({id = roomId})
                .update({
                    full_name = room.fullName or row.full_name or "",
                    ext_room_id = room.extRoomId or row.ext_room_id or ""
                })
                .exec("base", false)
        else
            local created = state.orm().table({"mt_room_types"})
                .create({
                    store_id = sid,
                    name = name,
                    full_name = room.fullName or "",
                    ext_room_id = room.extRoomId or ""
                })
                .exec("base")
            if created.err ~= nil or created.res == nil then
                stat.skipped = stat.skipped + 1
                room = nil
            else
                roomId = created.res.id
            end
        end

        -- 2. 房型每日房量：逐日 upsert（单行 map 只更新提供的键，nil 不覆盖已有值）
        local roomApply = { id = roomId, name = name, price = nil }
        table.insert(applyList, roomApply)
        if roomId and type(room.daily) == "table" then
            for _, d in ipairs(room.daily) do
                local date = normDate(d and d.date)
                if date == nil then
                    stat.skipped = stat.skipped + 1
                else
                    local t = parseTriple(d.raw)
                    local row = {
                        store_id = sid,
                        room_type_id = roomId,
                        date = date,
                        raw = d.raw or ""
                    }
                    if t then
                        row.remain = t.remain      -- 剩余房间（第 1 位）
                        row.reserve = t.reserve    -- 剩余预留房间（第 2 位）
                        row.sold = t.sold          -- 已售房间（第 3 位）
                    elseif d.remain ~= nil then
                        row.remain = toint(d.remain)  -- 清单页「余N」口径：剩余可售
                    end
                    if d.open ~= nil then
                        row.open = (d.open == true or d.open == 1 or d.open == "1") and 1 or 0
                    end
                    local r = state.orm().table({"mt_room_daily"})
                        .upsert({{"store_id", "room_type_id", "date"}, row})
                        .exec("base")
                    if r.err == nil then stat.daily = stat.daily + 1 else stat.skipped = stat.skipped + 1 end
                end
            end
        end

        -- 3. 产品与每日价格
        if roomId and type(room.goods) == "table" then
            for _, g in ipairs(room.goods) do
                if type(g) ~= "table" or g.goodsId == nil or g.goodsId == "" then
                    stat.skipped = stat.skipped + 1
                else
                    local gid = tostring(g.goodsId)
                    local tagsJson = "[]"
                    if type(g.tags) == "table" then
                        local ok, encoded = pcall(json.encode, g.tags)
                        if ok then tagsJson = encoded end
                    end
                    local gfound = state.orm().table({"mt_goods"})
                        .where({store_id = sid, ext_goods_id = gid}).first({}).exec("base", false)
                    local goodsRowId
                    if gfound.err == nil and type(gfound.res) == "table" and next(gfound.res) ~= nil then
                        local grow = gfound.res[1] or gfound.res
                        goodsRowId = grow.id
                        state.orm().table({"mt_goods"})
                            .where({id = goodsRowId})
                            .update({
                                room_type_id = roomId,
                                name = g.name or grow.name or "",
                                tags = tagsJson,
                                price_type = g.priceType or grow.price_type or "底价"
                            })
                            .exec("base", false)
                    else
                        local gcreated = state.orm().table({"mt_goods"})
                            .create({
                                store_id = sid,
                                room_type_id = roomId,
                                ext_goods_id = gid,
                                name = g.name or "",
                                tags = tagsJson,
                                price_type = g.priceType or "底价"
                            })
                            .exec("base")
                        if gcreated.err == nil and gcreated.res ~= nil then
                            goodsRowId = gcreated.res.id
                        end
                    end

                    if goodsRowId and type(g.daily) == "table" then
                        for _, pd in ipairs(g.daily) do
                            local date = normDate(pd and pd.date)
                            local price = pd and pd.price
                            -- 捕获最新底价（payload 日期升序，取首个有效价 = 最近一天）
                            if roomApply.price == nil and price ~= nil and price ~= "" then
                                roomApply.price = tonumber(price)
                            end
                            if date == nil or price == nil or price == "" then
                                -- 无价格日期跳过（不覆盖已有值）
                            else
                                local r = state.orm().table({"mt_goods_daily"})
                                    .upsert({{"store_id", "goods_id", "date"},
                                        {store_id = sid, goods_id = goodsRowId, date = date, price = tonumber(price)}})
                                    .exec("base")
                                if r.err == nil then stat.prices = stat.prices + 1 else stat.skipped = stat.skipped + 1 end
                            end
                        end
                    end
                    stat.goods = stat.goods + 1
                end
            end
        end

        stat.rooms = stat.rooms + 1
    end
end

-- 4. 以美团为准覆盖系统房型（用户配置：整体替换，本地房型归档保留外键）
--    - 绑定键 ext_room_id = mt_room_types.id（内部 id，同步稳定）
--    - 名称相同的本地房型直接收编（UNIQUE(store_id,name) 约束）
--    - 本地独有 / 本次未出现的美团房型 archived=1（默认隐藏，rooms 外键不断链）
local seenExt = {}
for _, ap in ipairs(applyList) do
    if ap.id ~= nil then
        local extKey = tostring(ap.id)
        seenExt[extKey] = true
        local upd = { archived = 0 }
        if ap.price then upd.price = ap.price end
        -- 按 ext_room_id 找已绑定的系统房型
        local bound = state.orm().table({"room_types"})
            .where({store_id = sid, ext_room_id = extKey}).first({}).exec("base", false)
        if bound.err == nil and type(bound.res) == "table" and next(bound.res) ~= nil then
            local row = bound.res[1] or bound.res
            state.orm().table({"room_types"}).where({id = row.id}).update(upd).exec("base", false)
            stat.applied = stat.applied + 1
        else
            -- 未绑定：同名本地房型收编，否则新建
            local byName = state.orm().table({"room_types"})
                .where({store_id = sid, name = ap.name}).first({}).exec("base", false)
            if byName.err == nil and type(byName.res) == "table" and next(byName.res) ~= nil then
                local row = byName.res[1] or byName.res
                local adopt = { ext_room_id = extKey, source = "meituan", archived = 0 }
                if ap.price then adopt.price = ap.price end
                state.orm().table({"room_types"}).where({id = row.id}).update(adopt).exec("base", false)
            else
                state.orm().table({"room_types"}).create({
                    store_id = sid,
                    name = ap.name,
                    price = ap.price or 0,
                    ext_room_id = extKey,
                    source = "meituan",
                    archived = 0
                }).exec("base")
            end
            stat.applied = stat.applied + 1
        end
    end
end

-- 归档：只动美团来源房型（跟随美团上下架）；手工建的本地房型（source=local）不受同步影响
-- 注：早期版本会把全部 local 房型归档，误伤手工房型，已修正
local allMt = state.orm().table({"room_types"})
    .where({store_id = sid, source = "meituan"}).find({}).exec("base", false)
if allMt.err == nil and type(allMt.res) == "table" then
    for _, row in ipairs(allMt.res) do
        if not seenExt[tostring(row.ext_room_id or "")] then
            state.orm().table({"room_types"}).where({id = row.id}).update({archived = 1}).exec("base", false)
        end
    end
end

ctx.json(200, {msg = "同步完成", stat = stat})

-- 功能：v5 三端数据流转（浏览器扩展 → 服务端 → app）：
--       配对码 + 美团房态快照（房型/产品/每日房量/每日价格）四张表
--       扩展凭配对码换取设备凭证（deviceauth），批量上报房态；
--       app 端按日期范围查询房价房量日历。
--       日期统一存完整 YYYY-MM-DD（扩展采集时补全年份，规避跨年歧义）

-- 配对码：app 登录态生成短码（common.short_token，6 位无混淆字母表），
-- 扩展凭码调 /api/ext/pair 换取设备凭证；一码一用，过期/已用即失效
CREATE TABLE IF NOT EXISTS pair_codes (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    store_id INTEGER NOT NULL,
    code TEXT NOT NULL UNIQUE,                -- 6 位短码（57^6 空间，接口配 iplimit 防爆破）
    expires_at DATETIME NOT NULL,             -- 10 分钟有效期（惰性校验 + 定时清理）
    used_at DATETIME NULL,                    -- 兑换时间（非空 = 已用，拒绝重复兑换）
    device_id TEXT DEFAULT '',                -- 兑换后记录设备 id（审计追溯）
    created_at DATETIME NOT NULL DEFAULT (datetime('now', 'localtime')),
    updated_at DATETIME NOT NULL DEFAULT (datetime('now', 'localtime'))
);

CREATE INDEX IF NOT EXISTS idx_pair_codes_store ON pair_codes(store_id);
CREATE INDEX IF NOT EXISTS idx_pair_codes_expires ON pair_codes(expires_at);

-- 美团房型快照（键 = store_id + name，name 为扩展采集的列表显示名）
CREATE TABLE IF NOT EXISTS mt_room_types (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    store_id INTEGER NOT NULL,
    name TEXT NOT NULL,                       -- 列表显示名（可能截断，作存储键保持稳定）
    full_name TEXT DEFAULT '',                -- 完整房型名（从产品名前缀提取，可能为空）
    ext_room_id TEXT DEFAULT '',              -- 美团房型 rowid（如 1019842467-1）
    created_at DATETIME NOT NULL DEFAULT (datetime('now', 'localtime')),
    updated_at DATETIME NOT NULL DEFAULT (datetime('now', 'localtime')),
    deleted_at DATETIME NULL,                 -- 软删除约定：增量同步感知删除
    UNIQUE(store_id, name)
);

CREATE INDEX IF NOT EXISTS idx_mt_rooms_store ON mt_room_types(store_id);

-- 美团产品（房型展开后的价格行，键 = store_id + ext_goods_id）
CREATE TABLE IF NOT EXISTS mt_goods (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    store_id INTEGER NOT NULL,
    room_type_id INTEGER NOT NULL,            -- 归属房型（mt_room_types.id，产品换房型时更新）
    ext_goods_id TEXT NOT NULL,               -- 美团产品 rowid（如 2577848573）
    name TEXT DEFAULT '',                     -- 完整产品名
    tags TEXT DEFAULT '[]',                   -- 标签 JSON 数组字符串（礼/EBK直连…）
    price_type TEXT DEFAULT '底价',            -- 底价 / 推荐底价
    created_at DATETIME NOT NULL DEFAULT (datetime('now', 'localtime')),
    updated_at DATETIME NOT NULL DEFAULT (datetime('now', 'localtime')),
    deleted_at DATETIME NULL,
    UNIQUE(store_id, ext_goods_id)
);

CREATE INDEX IF NOT EXISTS idx_mt_goods_store ON mt_goods(store_id);
CREATE INDEX IF NOT EXISTS idx_mt_goods_room ON mt_goods(room_type_id);

-- 房型每日房量（键 = store_id + room_type_id + date）
-- 三元组「剩余房间/剩余预留房间/已售房间」（语义经用户确认；早期版本误按「已订/超订/剩余」入库，v7 已纠正并存 raw 可回溯）
CREATE TABLE IF NOT EXISTS mt_room_daily (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    store_id INTEGER NOT NULL,
    room_type_id INTEGER NOT NULL,
    date TEXT NOT NULL,                       -- YYYY-MM-DD
    remain INTEGER NULL,                      -- 剩余房间（三元组第 1 位；v7 前的历史数据存的是第 3 位，v7 迁移重算）
    booked INTEGER NULL,                      -- （废弃列，v7 前误存剩余房间）
    oversell INTEGER NULL,                    -- （废弃列，v7 前误存剩余预留）
    raw TEXT DEFAULT '',                      -- 原始「a/b/c」串
    open INTEGER NULL,                        -- 开/关房状态（1=开房 0=关房 NULL=未知）
    created_at DATETIME NOT NULL DEFAULT (datetime('now', 'localtime')),
    updated_at DATETIME NOT NULL DEFAULT (datetime('now', 'localtime')),
    UNIQUE(store_id, room_type_id, date)
);

CREATE INDEX IF NOT EXISTS idx_mt_room_daily_date ON mt_room_daily(store_id, date);

-- 产品每日价格（键 = store_id + goods_id + date）
CREATE TABLE IF NOT EXISTS mt_goods_daily (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    store_id INTEGER NOT NULL,
    goods_id INTEGER NOT NULL,                -- mt_goods.id（内部 id，非美团 goodsId）
    date TEXT NOT NULL,                       -- YYYY-MM-DD
    price REAL NULL,
    created_at DATETIME NOT NULL DEFAULT (datetime('now', 'localtime')),
    updated_at DATETIME NOT NULL DEFAULT (datetime('now', 'localtime')),
    UNIQUE(store_id, goods_id, date)
);

CREATE INDEX IF NOT EXISTS idx_mt_goods_daily_date ON mt_goods_daily(store_id, date);

-- 功能：最终版建表脚本（合并 v1-v9）：酒店管理系统全量表结构
--       - room_types / rooms / orders / refunds：多租户（store_id），美团房型覆盖列（ext_room_id/source/archived）
--       - stores / staff：门店与门店账号（登录三要素：手机号 + 密码 + 美团酒店名称）
--         stores.staff_id = 店主账号外键；stores.mt_hotel_name = 绑定的美团酒店名称（登录校验用）
--       - order_verifications：入住人身份认证
--       - mt_room_types / mt_goods / mt_room_daily / mt_goods_daily：美团房态快照
--         （mt_room_daily 房量三元组语义：remain=剩余房间 / reserve=剩余预留房间 / sold=已售房间）
--       种子数据：7 房型 + 18 房间 + 2 家演示门店（宋境民宿 / 宋境民宿B）

-- ==================== 1. 门店与门店账号 ====================
-- phone 全局唯一（登录按手机号定位门店账号，无需门店选择）
CREATE TABLE IF NOT EXISTS staff (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    phone TEXT NOT NULL UNIQUE,
    nickname TEXT NOT NULL DEFAULT '',
    role TEXT NOT NULL DEFAULT 'staff' CHECK(role IN ('staff', 'manager')),
    password_hash TEXT NOT NULL,
    expires_at TEXT NULL,                    -- 账号有效期 "YYYY-MM-DD HH:MM:SS"（NULL=永久；新注册默认 7 天试用，激活码可延长）
                                             -- ⚠️ 必须声明 TEXT：DATETIME 列驱动读回会转成带 +8h 偏移的时间戳数值
    created_at DATETIME NOT NULL DEFAULT (datetime('now', 'localtime')),
    updated_at DATETIME NOT NULL DEFAULT (datetime('now', 'localtime'))
);

CREATE TABLE IF NOT EXISTS stores (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    name TEXT NOT NULL,
    code TEXT UNIQUE NOT NULL,
    status TEXT NOT NULL DEFAULT 'active' CHECK(status IN ('active', 'disabled')),
    staff_id INTEGER NULL,                    -- 店主账号（staff.id）
    mt_hotel_name TEXT NOT NULL DEFAULT '',   -- 绑定的美团酒店名称（登录三要素之一，空 = 未绑定不可登录）
    created_at DATETIME NOT NULL DEFAULT (datetime('now', 'localtime')),
    updated_at DATETIME NOT NULL DEFAULT (datetime('now', 'localtime'))
);

-- 门店归属单边绑定：stores.staff_id 指向店主账号（staff 表不存 store_id）
CREATE INDEX IF NOT EXISTS idx_stores_staff ON stores(staff_id);

-- 账号 ↔ 门店 多店绑定（一个手机号账号可绑定多家酒店，登录后可切换）
-- stores.staff_id 仍表示「店主」（注册开店时的账号）；普通绑定关系全在本表
CREATE TABLE IF NOT EXISTS staff_stores (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    staff_id INTEGER NOT NULL,
    store_id INTEGER NOT NULL,
    created_at DATETIME NOT NULL DEFAULT (datetime('now', 'localtime')),
    UNIQUE(staff_id, store_id)
);
CREATE INDEX IF NOT EXISTS idx_staff_stores_staff ON staff_stores(staff_id);
CREATE INDEX IF NOT EXISTS idx_staff_stores_store ON staff_stores(store_id);

-- ==================== 2. 房型与房间 ====================
CREATE TABLE IF NOT EXISTS room_types (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    store_id INTEGER NOT NULL,
    name TEXT NOT NULL,
    price REAL NOT NULL,
    capacity INTEGER NOT NULL DEFAULT 2,
    description TEXT DEFAULT '',
    ext_room_id TEXT DEFAULT '',              -- 绑定的美团房型（mt_room_types.id），空 = 本地房型
    source TEXT DEFAULT 'local',              -- local | meituan
    archived INTEGER DEFAULT 0,               -- 1 = 已被美团同步归档（默认隐藏，外键保留）
    created_at DATETIME NOT NULL DEFAULT (datetime('now', 'localtime')),
    updated_at DATETIME NOT NULL DEFAULT (datetime('now', 'localtime')),
    UNIQUE(store_id, name)
);

CREATE TABLE IF NOT EXISTS rooms (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    store_id INTEGER NOT NULL,
    room_number TEXT NOT NULL,
    floor INTEGER NOT NULL,
    room_type_id INTEGER NOT NULL,
    base_status TEXT NOT NULL DEFAULT 'clean',
    beds TEXT DEFAULT NULL,
    created_at DATETIME NOT NULL DEFAULT (datetime('now', 'localtime')),
    updated_at DATETIME NOT NULL DEFAULT (datetime('now', 'localtime')),
    UNIQUE(store_id, room_number)
);

-- ==================== 3. 订单与退款 ====================
CREATE TABLE IF NOT EXISTS orders (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    store_id INTEGER NOT NULL,
    order_no TEXT NOT NULL,
    room_id INTEGER NOT NULL,
    unit TEXT NOT NULL DEFAULT 'room',
    bed_name TEXT NULL,
    guest_name TEXT NOT NULL,
    phone TEXT DEFAULT '',
    check_in_date TEXT NOT NULL,
    check_out_date TEXT NOT NULL,
    status TEXT NOT NULL DEFAULT 'booked',
    source TEXT NOT NULL DEFAULT 'walk_in',
    amount REAL NOT NULL DEFAULT 0,
    deposit REAL NOT NULL DEFAULT 0,
    remark TEXT DEFAULT '',
    created_at DATETIME NOT NULL DEFAULT (datetime('now', 'localtime')),
    updated_at DATETIME NOT NULL DEFAULT (datetime('now', 'localtime')),
    UNIQUE(store_id, order_no)
);

CREATE TABLE IF NOT EXISTS refunds (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    store_id INTEGER NOT NULL,
    refund_no TEXT NOT NULL,
    order_id INTEGER NOT NULL,
    room_id INTEGER NOT NULL,
    unit TEXT NOT NULL,
    bed_name TEXT NULL,
    type TEXT NOT NULL,
    refund_amount REAL NOT NULL,
    original_amount REAL NOT NULL,
    check_out_date TEXT,
    original_nights INTEGER,
    actual_check_out_date TEXT,
    actual_nights INTEGER,
    reason TEXT DEFAULT '',
    created_at DATETIME NOT NULL DEFAULT (datetime('now', 'localtime')),
    UNIQUE(store_id, refund_no)
);

-- ==================== 4. 入住人身份认证 ====================
CREATE TABLE IF NOT EXISTS order_verifications (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    store_id INTEGER NOT NULL,
    order_id INTEGER NOT NULL,
    link_token TEXT NOT NULL UNIQUE,          -- osx.rand_token(32) 生成，64 字符 hex
    token_status TEXT NOT NULL DEFAULT 'active' CHECK(token_status IN ('active', 'expired', 'revoked')),
    expires_at DATETIME NOT NULL,
    guest_name TEXT NOT NULL DEFAULT '',
    phone TEXT NOT NULL DEFAULT '',
    id_card_no TEXT NOT NULL DEFAULT '',
    id_front_path TEXT NOT NULL DEFAULT '',   -- 相对 workdir 路径（sendfile 输出用）
    id_back_path TEXT NOT NULL DEFAULT '',
    submitted_at DATETIME NULL,
    review_status TEXT NOT NULL DEFAULT 'pending' CHECK(review_status IN ('pending', 'approved', 'rejected')),
    review_comment TEXT NOT NULL DEFAULT '',
    reviewed_by INTEGER NULL,                 -- staff.id
    reviewed_at DATETIME NULL,
    created_at DATETIME NOT NULL DEFAULT (datetime('now', 'localtime')),
    updated_at DATETIME NOT NULL DEFAULT (datetime('now', 'localtime')),
    UNIQUE(store_id, order_id)                -- 一个订单一条认证记录，重发链接=刷新 token
);

-- ==================== 5. 美团房态快照 ====================
-- 美团房型快照（键 = store_id + name，name 为扩展采集的列表显示名）
CREATE TABLE IF NOT EXISTS mt_room_types (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    store_id INTEGER NOT NULL,
    name TEXT NOT NULL,
    full_name TEXT DEFAULT '',
    ext_room_id TEXT DEFAULT '',
    created_at DATETIME NOT NULL DEFAULT (datetime('now', 'localtime')),
    updated_at DATETIME NOT NULL DEFAULT (datetime('now', 'localtime')),
    deleted_at DATETIME NULL,                 -- 软删除约定：增量同步感知删除
    UNIQUE(store_id, name)
);

-- 美团产品（房型展开后的价格行，键 = store_id + ext_goods_id）
CREATE TABLE IF NOT EXISTS mt_goods (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    store_id INTEGER NOT NULL,
    room_type_id INTEGER NOT NULL,            -- 归属房型（mt_room_types.id）
    ext_goods_id TEXT NOT NULL,               -- 美团产品 rowid
    name TEXT DEFAULT '',
    tags TEXT DEFAULT '[]',
    price_type TEXT DEFAULT '底价',
    created_at DATETIME NOT NULL DEFAULT (datetime('now', 'localtime')),
    updated_at DATETIME NOT NULL DEFAULT (datetime('now', 'localtime')),
    deleted_at DATETIME NULL,
    UNIQUE(store_id, ext_goods_id)
);

-- 房型每日房量（键 = store_id + room_type_id + date）
-- 三元组语义（美团 EBK）：remain=剩余房间 / reserve=剩余预留房间 / sold=已售房间
CREATE TABLE IF NOT EXISTS mt_room_daily (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    store_id INTEGER NOT NULL,
    room_type_id INTEGER NOT NULL,
    date TEXT NOT NULL,                       -- YYYY-MM-DD
    remain INTEGER NULL,
    reserve INTEGER NULL,
    sold INTEGER NULL,
    raw TEXT DEFAULT '',                      -- 原始「a/b/c」串
    open INTEGER NULL,                        -- 开/关房状态（1=开房 0=关房 NULL=未知）
    created_at DATETIME NOT NULL DEFAULT (datetime('now', 'localtime')),
    updated_at DATETIME NOT NULL DEFAULT (datetime('now', 'localtime')),
    UNIQUE(store_id, room_type_id, date)
);

-- 产品每日价格（键 = store_id + goods_id + date）
CREATE TABLE IF NOT EXISTS mt_goods_daily (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    store_id INTEGER NOT NULL,
    goods_id INTEGER NOT NULL,                -- mt_goods.id（内部 id）
    date TEXT NOT NULL,                       -- YYYY-MM-DD
    price REAL NULL,
    created_at DATETIME NOT NULL DEFAULT (datetime('now', 'localtime')),
    updated_at DATETIME NOT NULL DEFAULT (datetime('now', 'localtime')),
    UNIQUE(store_id, goods_id, date)
);

-- 美团采集订单快照（键 = store_id + ext_order_id，幂等 upsert 天然去重）
-- 字段与扩展 content.js 解析结果一一对应；check_in/check_out 存 YYYY-MM-DD
-- （扩展采集为 MM-DD，上报时自动补年；跨年退宿按「离店<入住则加一年」兜底）
CREATE TABLE IF NOT EXISTS mt_orders (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    store_id INTEGER NOT NULL,
    ext_order_id TEXT NOT NULL,               -- 美团订单号
    hotel TEXT DEFAULT '',
    room_name TEXT DEFAULT '',
    room_count INTEGER NULL,                  -- 间数
    cancel_policy TEXT DEFAULT '',
    check_in TEXT DEFAULT '',                 -- YYYY-MM-DD
    check_out TEXT DEFAULT '',                -- YYYY-MM-DD
    nights INTEGER NULL,
    base_price REAL NULL,                     -- 底价
    guest_name TEXT DEFAULT '',               -- 顾客（脱敏姓名）
    guest_phone TEXT DEFAULT '',              -- 顾客手机号（手工录入订单用，采集单常为空）
    status TEXT DEFAULT '',
    tags TEXT DEFAULT '[]',                   -- JSON 数组：天天特价/EBK直连等
    purchase_time TEXT DEFAULT '',            -- YYYY-MM-DD HH:MM:SS
    total_night INTEGER NULL,                 -- 预订总间夜
    refunded_night INTEGER NULL,              -- 已退款间夜
    first_seen_at DATETIME NOT NULL DEFAULT (datetime('now', 'localtime')),
    updated_at DATETIME NOT NULL DEFAULT (datetime('now', 'localtime')),
    UNIQUE(store_id, ext_order_id)
);

-- ==================== 5.5 激活码（账号试用期开通） ====================
-- 模型：管理员（superadmin）生成激活码（自带 months 时长）；账号试用到期后在待激活页
--       输入激活码 → staff.expires_at = max(now, 原到期) + months 月，码置 used 一次性消费。
--       superadmin 续约接口：code.months += delta（支持负号扣减）；码已使用时同步延长使用者有效期。
CREATE TABLE IF NOT EXISTS activation_codes (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    code TEXT NOT NULL UNIQUE,                -- 激活码（XXXX-XXXX-XXXX，无混淆字符集）
    months REAL NOT NULL DEFAULT 1,           -- 兑换时长（月），支持小数；renew 可加负数
    status TEXT NOT NULL DEFAULT 'unused' CHECK(status IN ('unused', 'used', 'disabled')),
    note TEXT DEFAULT '',                     -- 备注（发给谁/订单号等）
    used_by_staff_id INTEGER NULL,            -- 兑换账号
    used_at TEXT NULL,                        -- ⚠️ TEXT：DATETIME 列驱动读回会带 +8h 偏移
    created_at TEXT NOT NULL DEFAULT (datetime('now', 'localtime')),
    updated_at TEXT NOT NULL DEFAULT (datetime('now', 'localtime'))
);
CREATE INDEX IF NOT EXISTS idx_activation_codes_status ON activation_codes(status);
-- 内置种子激活码（测试/演示用：--test 独立测试库每次重建，本行只在全新库生效）
INSERT INTO activation_codes (code, months, note) VALUES
    ('SEED-TEST-0001', 1, '内置测试激活码（1个月）'),
    ('SEED-TEST-0002', 12, '内置测试激活码（12个月）');

-- ==================== 6. 索引 ====================
CREATE INDEX IF NOT EXISTS idx_room_types_store ON room_types(store_id);
CREATE INDEX IF NOT EXISTS idx_room_types_ext ON room_types(store_id, ext_room_id);
CREATE INDEX IF NOT EXISTS idx_rooms_store ON rooms(store_id);
CREATE INDEX IF NOT EXISTS idx_orders_store ON orders(store_id);
CREATE INDEX IF NOT EXISTS idx_orders_room_dates ON orders(room_id, check_in_date, check_out_date);
CREATE INDEX IF NOT EXISTS idx_orders_status ON orders(status);
CREATE INDEX IF NOT EXISTS idx_refunds_order_id ON refunds(order_id);
CREATE INDEX IF NOT EXISTS idx_refunds_store ON refunds(store_id);
CREATE INDEX IF NOT EXISTS idx_verifications_store ON order_verifications(store_id);
CREATE INDEX IF NOT EXISTS idx_verifications_order ON order_verifications(order_id);
CREATE INDEX IF NOT EXISTS idx_mt_rooms_store ON mt_room_types(store_id);
CREATE INDEX IF NOT EXISTS idx_mt_goods_store ON mt_goods(store_id);
CREATE INDEX IF NOT EXISTS idx_mt_goods_room ON mt_goods(room_type_id);
CREATE INDEX IF NOT EXISTS idx_mt_room_daily_date ON mt_room_daily(store_id, date);
CREATE INDEX IF NOT EXISTS idx_mt_goods_daily_date ON mt_goods_daily(store_id, date);
CREATE INDEX IF NOT EXISTS idx_mt_orders_store ON mt_orders(store_id);
CREATE INDEX IF NOT EXISTS idx_mt_orders_purchase ON mt_orders(store_id, purchase_time DESC);

-- ==================== 7. 种子数据 ====================
-- 演示门店（staff_id 在账号插入后回写）
INSERT INTO stores (id, name, code, mt_hotel_name) VALUES
    (1, '演示门店', 'demo', '宋境民宿'),
    (2, '演示门店B', 'demo-b', '宋境民宿B');

-- 种子门店管理员（[[password]] 前缀由迁移器转 argon2id，明文密码 store123456）
INSERT INTO staff (id, phone, nickname, role, password_hash) VALUES
    (1, '13800000001', '门店管理员', 'manager', '[[password]]store123456'),
    (2, '13800000002', 'B店管理员', 'manager', '[[password]]store123456');

UPDATE stores SET staff_id = 1 WHERE id = 1;
UPDATE stores SET staff_id = 2 WHERE id = 2;

-- 种子绑定关系（账号 ↔ 门店）
INSERT INTO staff_stores (staff_id, store_id) VALUES (1, 1), (2, 2);

-- 房型 id 映射：1=大床房 2=双床房 3=商务房 4=豪华套房 5=家庭房 6=青旅四人间 7=青旅六人间
INSERT INTO room_types (store_id, name, price, capacity, description) VALUES
    (1, '大床房', 388, 2, '一张大床，适合商务出行'),
    (1, '双床房', 368, 2, '两张单人床，适合结伴出游'),
    (1, '商务房', 458, 2, '含办公区，适合商务客人'),
    (1, '豪华套房', 888, 3, '独立客厅，豪华装修'),
    (1, '家庭房', 228, 3, '适合带孩子的家庭，可住 2 大 1 小'),
    (1, '青旅四人间', 65, 4, '按床位预订的青旅四人间'),
    (1, '青旅六人间', 55, 6, '按床位预订的青旅六人间');

INSERT INTO rooms (store_id, room_number, floor, room_type_id, base_status, beds) VALUES
    (1, '101', 1, 1, 'clean', NULL),
    (1, '102', 1, 2, 'clean', NULL),
    (1, '103', 1, 3, 'clean', NULL),
    (1, '104', 1, 1, 'clean', NULL),
    (1, '105', 1, 2, 'clean', NULL),
    (1, '106', 1, 3, 'clean', NULL),
    (1, '201', 2, 1, 'clean', NULL),
    (1, '202', 2, 2, 'clean', NULL),
    (1, '203', 2, 4, 'clean', NULL),
    (1, '204', 2, 3, 'clean', NULL),
    (1, '205', 2, 5, 'clean', NULL),
    (1, '206', 2, 2, 'clean', NULL),
    (1, '301', 3, 1, 'clean', NULL),
    (1, '302', 3, 2, 'clean', NULL),
    (1, '303', 3, 6, 'clean', '[{"name":"床位A","price":65},{"name":"床位B","price":65},{"name":"床位C","price":65},{"name":"床位D","price":65}]'),
    (1, '304', 3, 3, 'clean', NULL),
    (1, '305', 3, 5, 'clean', NULL),
    (1, '306', 3, 7, 'clean', '[{"name":"床位A","price":55},{"name":"床位B","price":55},{"name":"床位C","price":55},{"name":"床位D","price":55},{"name":"床位E","price":55},{"name":"床位F","price":55}]');

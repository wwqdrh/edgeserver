-- 功能：v3 多租户改造：新增 stores/staff 表；room_types/rooms/orders/refunds 重建加 store_id，
--       唯一约束改为门店内组合唯一；存量数据归入默认门店（id=1，演示门店）

-- ==================== 1. 门店与门店账号 ====================
CREATE TABLE IF NOT EXISTS stores (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    name TEXT NOT NULL,
    code TEXT UNIQUE NOT NULL,
    status TEXT NOT NULL DEFAULT 'active' CHECK(status IN ('active', 'disabled')),
    created_at DATETIME NOT NULL DEFAULT (datetime('now', 'localtime')),
    updated_at DATETIME NOT NULL DEFAULT (datetime('now', 'localtime'))
);

-- phone 全局唯一（登录按手机号定位门店账号，无需门店选择）
CREATE TABLE IF NOT EXISTS staff (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    store_id INTEGER NOT NULL,
    phone TEXT NOT NULL UNIQUE,
    nickname TEXT NOT NULL DEFAULT '',
    role TEXT NOT NULL DEFAULT 'staff' CHECK(role IN ('staff', 'manager')),
    password_hash TEXT NOT NULL,
    created_at DATETIME NOT NULL DEFAULT (datetime('now', 'localtime')),
    updated_at DATETIME NOT NULL DEFAULT (datetime('now', 'localtime'))
);
CREATE INDEX IF NOT EXISTS idx_staff_store ON staff(store_id);

-- 默认门店：v1/v2 的存量数据全部归入
INSERT INTO stores (id, name, code) VALUES (1, '演示门店', 'demo');

-- 种子门店管理员（[[password]] 前缀由迁移器转 argon2id，明文密码 store123456）
INSERT INTO staff (store_id, phone, nickname, role, password_hash) VALUES
    (1, '13800000001', '门店管理员', 'manager', '[[password]]store123456');

-- 第二家种子门店（多门店数据隔离验证用，无业务数据）
INSERT INTO stores (id, name, code) VALUES (2, '演示门店B', 'demo-b');
INSERT INTO staff (store_id, phone, nickname, role, password_hash) VALUES
    (2, '13800000002', 'B店管理员', 'manager', '[[password]]store123456');

-- ==================== 2. room_types 重建 ====================
CREATE TABLE room_types_new (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    store_id INTEGER NOT NULL,
    name TEXT NOT NULL,
    price REAL NOT NULL,
    capacity INTEGER NOT NULL DEFAULT 2,
    description TEXT DEFAULT '',
    created_at DATETIME NOT NULL DEFAULT (datetime('now', 'localtime')),
    updated_at DATETIME NOT NULL DEFAULT (datetime('now', 'localtime')),
    UNIQUE(store_id, name)
);
INSERT INTO room_types_new (id, store_id, name, price, capacity, description, created_at, updated_at)
    SELECT id, 1, name, price, capacity, description, created_at, updated_at FROM room_types;
DROP TABLE room_types;
ALTER TABLE room_types_new RENAME TO room_types;

-- ==================== 3. rooms 重建 ====================
CREATE TABLE rooms_new (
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
INSERT INTO rooms_new (id, store_id, room_number, floor, room_type_id, base_status, beds, created_at, updated_at)
    SELECT id, 1, room_number, floor, room_type_id, base_status, beds, created_at, updated_at FROM rooms;
DROP TABLE rooms;
ALTER TABLE rooms_new RENAME TO rooms;

-- ==================== 4. orders 重建 ====================
CREATE TABLE orders_new (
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
INSERT INTO orders_new (id, store_id, order_no, room_id, unit, bed_name, guest_name, phone,
                        check_in_date, check_out_date, status, source, amount, deposit, remark,
                        created_at, updated_at)
    SELECT id, 1, order_no, room_id, unit, bed_name, guest_name, phone,
           check_in_date, check_out_date, status, source, amount, deposit, remark,
           created_at, updated_at
    FROM orders;
DROP TABLE orders;
ALTER TABLE orders_new RENAME TO orders;

-- ==================== 5. refunds 重建 ====================
CREATE TABLE refunds_new (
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
INSERT INTO refunds_new (id, store_id, refund_no, order_id, room_id, unit, bed_name, type,
                         refund_amount, original_amount, check_out_date, original_nights,
                         actual_check_out_date, actual_nights, reason, created_at)
    SELECT id, 1, refund_no, order_id, room_id, unit, bed_name, type,
           refund_amount, original_amount, check_out_date, original_nights,
           actual_check_out_date, actual_nights, reason, created_at
    FROM refunds;
DROP TABLE refunds;
ALTER TABLE refunds_new RENAME TO refunds;

-- ==================== 6. 索引 ====================
CREATE INDEX IF NOT EXISTS idx_room_types_store ON room_types(store_id);
CREATE INDEX IF NOT EXISTS idx_rooms_store ON rooms(store_id);
CREATE INDEX IF NOT EXISTS idx_orders_store ON orders(store_id);
CREATE INDEX IF NOT EXISTS idx_orders_room_dates ON orders(room_id, check_in_date, check_out_date);
CREATE INDEX IF NOT EXISTS idx_orders_status ON orders(status);
CREATE INDEX IF NOT EXISTS idx_refunds_order_id ON refunds(order_id);
CREATE INDEX IF NOT EXISTS idx_refunds_store ON refunds(store_id);

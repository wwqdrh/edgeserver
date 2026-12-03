-- 功能：v3 回滚：删除 stores/staff，业务表重建回单门店结构（去掉 store_id 与组合唯一索引）

DROP TABLE IF EXISTS staff;
DROP TABLE IF EXISTS stores;

-- room_types 回滚
CREATE TABLE room_types_old (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    name TEXT UNIQUE NOT NULL,
    price REAL NOT NULL,
    capacity INTEGER NOT NULL DEFAULT 2,
    description TEXT DEFAULT '',
    created_at DATETIME NOT NULL DEFAULT (datetime('now', 'localtime')),
    updated_at DATETIME NOT NULL DEFAULT (datetime('now', 'localtime'))
);
INSERT INTO room_types_old (id, name, price, capacity, description, created_at, updated_at)
    SELECT id, name, price, capacity, description, created_at, updated_at FROM room_types;
DROP TABLE room_types;
ALTER TABLE room_types_old RENAME TO room_types;

-- rooms 回滚
CREATE TABLE rooms_old (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    room_number TEXT UNIQUE NOT NULL,
    floor INTEGER NOT NULL,
    room_type_id INTEGER NOT NULL,
    base_status TEXT NOT NULL DEFAULT 'clean',
    beds TEXT DEFAULT NULL,
    created_at DATETIME NOT NULL DEFAULT (datetime('now', 'localtime')),
    updated_at DATETIME NOT NULL DEFAULT (datetime('now', 'localtime'))
);
INSERT INTO rooms_old (id, room_number, floor, room_type_id, base_status, beds, created_at, updated_at)
    SELECT id, room_number, floor, room_type_id, base_status, beds, created_at, updated_at FROM rooms;
DROP TABLE rooms;
ALTER TABLE rooms_old RENAME TO rooms;

-- orders 回滚
CREATE TABLE orders_old (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    order_no TEXT UNIQUE NOT NULL,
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
    updated_at DATETIME NOT NULL DEFAULT (datetime('now', 'localtime'))
);
INSERT INTO orders_old (id, order_no, room_id, unit, bed_name, guest_name, phone,
                        check_in_date, check_out_date, status, source, amount, deposit, remark,
                        created_at, updated_at)
    SELECT id, order_no, room_id, unit, bed_name, guest_name, phone,
           check_in_date, check_out_date, status, source, amount, deposit, remark,
           created_at, updated_at
    FROM orders;
DROP TABLE orders;
ALTER TABLE orders_old RENAME TO orders;

-- refunds 回滚
CREATE TABLE refunds_old (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    refund_no TEXT UNIQUE NOT NULL,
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
    created_at DATETIME NOT NULL DEFAULT (datetime('now', 'localtime'))
);
INSERT INTO refunds_old (id, refund_no, order_id, room_id, unit, bed_name, type,
                         refund_amount, original_amount, check_out_date, original_nights,
                         actual_check_out_date, actual_nights, reason, created_at)
    SELECT id, refund_no, order_id, room_id, unit, bed_name, type,
           refund_amount, original_amount, check_out_date, original_nights,
           actual_check_out_date, actual_nights, reason, created_at
    FROM refunds;
DROP TABLE refunds;
ALTER TABLE refunds_old RENAME TO refunds;

-- 业务索引回滚
CREATE INDEX IF NOT EXISTS idx_orders_room_dates ON orders(room_id, check_in_date, check_out_date);
CREATE INDEX IF NOT EXISTS idx_orders_status ON orders(status);
CREATE INDEX IF NOT EXISTS idx_refunds_order_id ON refunds(order_id);

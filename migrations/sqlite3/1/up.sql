-- 功能：v1 建表脚本：room_types / rooms / orders / refunds 四张表及索引（按 API 契约第 1 节）
CREATE TABLE IF NOT EXISTS room_types (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    name TEXT UNIQUE NOT NULL,
    price REAL NOT NULL,
    capacity INTEGER NOT NULL DEFAULT 2,
    description TEXT DEFAULT '',
    created_at DATETIME NOT NULL DEFAULT (datetime('now', 'localtime')),
    updated_at DATETIME NOT NULL DEFAULT (datetime('now', 'localtime'))
);

CREATE TABLE IF NOT EXISTS rooms (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    room_number TEXT UNIQUE NOT NULL,
    floor INTEGER NOT NULL,
    room_type_id INTEGER NOT NULL,
    base_status TEXT NOT NULL DEFAULT 'clean',
    beds TEXT DEFAULT NULL,
    created_at DATETIME NOT NULL DEFAULT (datetime('now', 'localtime')),
    updated_at DATETIME NOT NULL DEFAULT (datetime('now', 'localtime'))
);

CREATE TABLE IF NOT EXISTS orders (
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

CREATE TABLE IF NOT EXISTS refunds (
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

CREATE INDEX IF NOT EXISTS idx_orders_room_dates ON orders(room_id, check_in_date, check_out_date);
CREATE INDEX IF NOT EXISTS idx_orders_status ON orders(status);
CREATE INDEX IF NOT EXISTS idx_refunds_order_id ON refunds(order_id);

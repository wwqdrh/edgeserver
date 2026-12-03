-- 回滚 v8：恢复 pair_codes 表（一次性配对码，已废弃仅存档）
CREATE TABLE IF NOT EXISTS pair_codes (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    store_id INTEGER NOT NULL,
    code TEXT NOT NULL UNIQUE,
    expires_at TEXT NOT NULL,
    used INTEGER NOT NULL DEFAULT 0,
    created_at TEXT NOT NULL DEFAULT (datetime('now','localtime'))
);

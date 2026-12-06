-- 门店营业设置：入住/退房时间基准（订单状态自动流转用，惰性触发）
CREATE TABLE store_settings (
    store_id INTEGER PRIMARY KEY,
    checkin_time TEXT NOT NULL DEFAULT '12:00',   -- 入住时间 HH:mm，超过即自动置 checked_in
    checkout_time TEXT NOT NULL DEFAULT '14:00',  -- 退房时间 HH:mm，超过即自动置 checked_out（房间联动置脏）
    updated_at DATETIME NOT NULL DEFAULT (datetime('now', 'localtime'))
);

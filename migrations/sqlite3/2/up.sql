-- 房型预订方式：room=整房预订（默认） / bed=床位房（按床位预订，房间需配 beds）
ALTER TABLE room_types ADD COLUMN mode TEXT NOT NULL DEFAULT 'room';
-- 种子青旅房型补床位房标记（历史库与新建库口径一致）
UPDATE room_types SET mode = 'bed' WHERE name LIKE '%青旅%';

-- 功能：v6 回滚：移除 room_types 的美团绑定列（SQLite 3.31- 不支持 DROP COLUMN 时需重建表，此处按新版直接删）
ALTER TABLE room_types DROP COLUMN ext_room_id;
ALTER TABLE room_types DROP COLUMN source;
ALTER TABLE room_types DROP COLUMN archived;
DROP INDEX IF EXISTS idx_room_types_ext;

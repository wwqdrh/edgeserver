-- 迁移 v7 回滚：移除 reserve / sold 列（历史数据不还原，raw 可回溯）

ALTER TABLE mt_room_daily DROP COLUMN reserve;
ALTER TABLE mt_room_daily DROP COLUMN sold;

-- 功能：v1 回滚脚本：删除四张表及索引
DROP INDEX IF EXISTS idx_refunds_order_id;
DROP INDEX IF EXISTS idx_orders_status;
DROP INDEX IF EXISTS idx_orders_room_dates;
DROP TABLE IF EXISTS refunds;
DROP TABLE IF EXISTS orders;
DROP TABLE IF EXISTS rooms;
DROP TABLE IF EXISTS room_types;

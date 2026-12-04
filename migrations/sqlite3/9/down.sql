-- 迁移 v9 回滚：移除美团酒店绑定列
ALTER TABLE stores DROP COLUMN mt_hotel_name;

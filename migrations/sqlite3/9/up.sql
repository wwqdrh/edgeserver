-- 迁移 v9：门店绑定美团酒店（stores.mt_hotel_name）
-- 绑定关系补全：staff.store_id 已关联门店，缺的是「门店 ↔ 美团酒店名称」——
-- 美团酒店名称是登录三要素之一（手机号 + 密码 + 美团酒店名称），
-- 绑定动作由 superadmin 服务函数 adminfuncs/bind-store.lua 执行（校验手机号密码后写入）。
ALTER TABLE stores ADD COLUMN mt_hotel_name TEXT NOT NULL DEFAULT '';

-- 种子绑定：两家演示门店（本地开发与测试开箱即用；线上新门店由服务函数绑定后才可登录）
UPDATE stores SET mt_hotel_name = '宋境民宿'  WHERE id = 1 AND mt_hotel_name = '';
UPDATE stores SET mt_hotel_name = '宋境民宿B' WHERE id = 2 AND mt_hotel_name = '';

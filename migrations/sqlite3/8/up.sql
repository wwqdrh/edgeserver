-- 迁移 v8：配对码方案废弃（扩展改用门店账号密码登录，与 app 同一 JWT 鉴权体系）
DROP TABLE IF EXISTS pair_codes;

-- 功能：v6 美团房型覆盖系统房型（以美团为准）：
--       room_types 增加美团绑定与归档列；同步上报后自动把美团房型 upsert 进
--       room_types（ext_room_id 绑定 mt_room_types.id，name/price 跟随美团），
--       本地独有房型 archived=1 保留（rooms 外键不断链，界面默认隐藏）。

ALTER TABLE room_types ADD COLUMN ext_room_id TEXT DEFAULT '';   -- 绑定的美团房型（mt_room_types.id），空 = 本地房型
ALTER TABLE room_types ADD COLUMN source TEXT DEFAULT 'local';   -- local | meituan
ALTER TABLE room_types ADD COLUMN archived INTEGER DEFAULT 0;    -- 1 = 已被美团同步归档（默认隐藏，外键保留）

CREATE INDEX IF NOT EXISTS idx_room_types_ext ON room_types(store_id, ext_room_id);

-- 迁移 v7：mt_room_daily 房量三元组语义纠正
-- 美团 EBK 实际语义（用户确认）：「剩余房间 / 剩余预留房间 / 已售房间」
-- 早期版本误按「已订/超订/剩余」入库：booked←第1位(实为剩余)、oversell←第2位(实为剩余预留)、remain←第3位(实为已售)
-- 本迁移：1) 新增 reserve / sold 列；2) 对带三元组 raw 的历史行按正确语义重算
--   （清单页「余N」口径的行 raw 为空、remain 语义本就正确，不动）

ALTER TABLE mt_room_daily ADD COLUMN reserve INTEGER NULL;  -- 剩余预留房间（三元组第 2 位）
ALTER TABLE mt_room_daily ADD COLUMN sold INTEGER NULL;     -- 已售房间（三元组第 3 位）

-- 重算：RHS 取更新前的旧值——remain←booked(第1位)，reserve←oversell(第2位)，sold←remain(第3位)
UPDATE mt_room_daily
SET remain  = booked,
    reserve = oversell,
    sold    = remain
WHERE raw GLOB '[0-9]*/[0-9]*/[0-9]*';

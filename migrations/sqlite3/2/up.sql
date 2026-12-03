-- 功能：v2 种子数据：7 个房型 + 18 个房间（复刻 src/data/seedData.js，303 四人间 4 床 ¥65、306 六人间 6 床 ¥55，不插订单）
INSERT INTO room_types (name, price, capacity, description) VALUES
    ('大床房', 388, 2, '一张大床，适合商务出行'),
    ('双床房', 368, 2, '两张单人床，适合结伴出游'),
    ('商务房', 458, 2, '含办公区，适合商务客人'),
    ('豪华套房', 888, 3, '独立客厅，豪华装修'),
    ('家庭房', 228, 3, '适合带孩子的家庭，可住 2 大 1 小'),
    ('青旅四人间', 65, 4, '按床位预订的青旅四人间'),
    ('青旅六人间', 55, 6, '按床位预订的青旅六人间');

-- 房型 id 映射：1=大床房 2=双床房 3=商务房 4=豪华套房 5=家庭房 6=青旅四人间 7=青旅六人间
INSERT INTO rooms (room_number, floor, room_type_id, base_status, beds) VALUES
    ('101', 1, 1, 'clean', NULL),
    ('102', 1, 2, 'clean', NULL),
    ('103', 1, 3, 'clean', NULL),
    ('104', 1, 1, 'clean', NULL),
    ('105', 1, 2, 'clean', NULL),
    ('106', 1, 3, 'clean', NULL),
    ('201', 2, 1, 'clean', NULL),
    ('202', 2, 2, 'clean', NULL),
    ('203', 2, 4, 'clean', NULL),
    ('204', 2, 3, 'clean', NULL),
    ('205', 2, 5, 'clean', NULL),
    ('206', 2, 2, 'clean', NULL),
    ('301', 3, 1, 'clean', NULL),
    ('302', 3, 2, 'clean', NULL),
    ('303', 3, 6, 'clean', '[{"name":"床位A","price":65},{"name":"床位B","price":65},{"name":"床位C","price":65},{"name":"床位D","price":65}]'),
    ('304', 3, 3, 'clean', NULL),
    ('305', 3, 5, 'clean', NULL),
    ('306', 3, 7, 'clean', '[{"name":"床位A","price":55},{"name":"床位B","price":55},{"name":"床位C","price":55},{"name":"床位D","price":55},{"name":"床位E","price":55},{"name":"床位F","price":55}]');

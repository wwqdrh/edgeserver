-- 功能：v4 入住人身份认证：order_verifications 表
--       管理员为订单签发临时认证链接（随机 token + 过期时间），
--       顾客凭链接免登录提交基本信息 + 身份证正反面照片，管理员审核通过/驳回

CREATE TABLE IF NOT EXISTS order_verifications (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    store_id INTEGER NOT NULL,
    order_id INTEGER NOT NULL,

    -- 认证链接凭据（osx.rand_token(32) 生成，64 字符 hex，不可猜测）
    link_token TEXT NOT NULL UNIQUE,
    token_status TEXT NOT NULL DEFAULT 'active' CHECK(token_status IN ('active', 'expired', 'revoked')),
    expires_at DATETIME NOT NULL,

    -- 顾客提交的信息（提交后填充）
    guest_name TEXT NOT NULL DEFAULT '',
    phone TEXT NOT NULL DEFAULT '',
    id_card_no TEXT NOT NULL DEFAULT '',
    id_front_path TEXT NOT NULL DEFAULT '',   -- 相对 workdir 路径（sendfile 输出用）
    id_back_path TEXT NOT NULL DEFAULT '',
    submitted_at DATETIME NULL,

    -- 管理员审核
    review_status TEXT NOT NULL DEFAULT 'pending' CHECK(review_status IN ('pending', 'approved', 'rejected')),
    review_comment TEXT NOT NULL DEFAULT '',
    reviewed_by INTEGER NULL,                 -- staff.id
    reviewed_at DATETIME NULL,

    created_at DATETIME NOT NULL DEFAULT (datetime('now', 'localtime')),
    updated_at DATETIME NOT NULL DEFAULT (datetime('now', 'localtime')),
    UNIQUE(store_id, order_id)                -- 一个订单一条认证记录，重发链接=刷新 token
);

CREATE INDEX IF NOT EXISTS idx_verifications_store ON order_verifications(store_id);
CREATE INDEX IF NOT EXISTS idx_verifications_order ON order_verifications(order_id);

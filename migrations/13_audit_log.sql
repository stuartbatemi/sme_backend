-- 13_audit_log.sql
-- Recreated from utils/auditLog.js (the original file was missing).
-- Columns match the INSERT exactly: user_id, action, entity_type,
-- entity_id, meta, ip_address, user_agent. No foreign key on purpose:
-- the audit trail must survive even if a user row is deleted.
CREATE TABLE IF NOT EXISTS audit_log (
    id          BIGINT UNSIGNED AUTO_INCREMENT PRIMARY KEY,
    user_id     INT UNSIGNED    DEFAULT NULL,
    action      VARCHAR(100)    NOT NULL,
    entity_type VARCHAR(50)     DEFAULT NULL,
    entity_id   BIGINT UNSIGNED DEFAULT NULL,
    meta        JSON            DEFAULT NULL,
    ip_address  VARCHAR(45)     DEFAULT NULL,
    user_agent  VARCHAR(255)    DEFAULT NULL,
    created_at  DATETIME        NOT NULL DEFAULT CURRENT_TIMESTAMP,
    INDEX idx_user_id    (user_id),
    INDEX idx_action     (action),
    INDEX idx_entity     (entity_type, entity_id),
    INDEX idx_created_at (created_at)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

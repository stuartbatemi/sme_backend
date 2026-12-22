-- 14_street_insights.sql
-- Optional "street reality" questions asked after a person picks a path.
-- One row per (visitor, question): answering again UPDATES the row, so the data
-- is never inflated by repeats. visitor_id is a random id made in the browser
-- (not personal data); user_id is filled only when the person is logged in.
-- No foreign key on purpose, like audit_log: answers must survive account removal.
CREATE TABLE IF NOT EXISTS street_insights (
    id            BIGINT UNSIGNED AUTO_INCREMENT PRIMARY KEY,
    visitor_id    VARCHAR(64)   NOT NULL,
    user_id       INT UNSIGNED  DEFAULT NULL,
    path_type     ENUM('A', 'B') DEFAULT NULL,
    question_key  VARCHAR(40)   NOT NULL,
    answer_choice VARCHAR(255)  DEFAULT NULL,   -- comma-separated option keys
    answer_text   VARCHAR(500)  DEFAULT NULL,   -- free text ("other" / open question)
    language      VARCHAR(5)    DEFAULT NULL,
    created_at    DATETIME      NOT NULL DEFAULT CURRENT_TIMESTAMP,
    updated_at    DATETIME      NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
    UNIQUE KEY uq_visitor_question (visitor_id, question_key),
    INDEX idx_question (question_key),
    INDEX idx_user (user_id),
    INDEX idx_created (created_at)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

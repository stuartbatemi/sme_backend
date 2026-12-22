-- fursa_full_setup.sql — builds the whole Fursa database from scratch on TiDB/MySQL.
-- No USE or CREATE DATABASE line: it runs inside whatever database the connection selects.

-- ===== schema.sql =====
-- ============================================================
-- SME ADVISORY APP — MySQL Database Schema
-- Run this entire file in MySQL Workbench once.
-- Database: sme_project (you already have this)
-- ============================================================

-- ----------------------------------------------------------------
-- TABLE 1: users
-- Stores Premium user accounts only.
-- Regular users are never saved to the database.
-- ----------------------------------------------------------------
CREATE TABLE IF NOT EXISTS users (
    id            INT UNSIGNED AUTO_INCREMENT PRIMARY KEY,
    full_name     VARCHAR(120)        NOT NULL,
    email         VARCHAR(255)        NOT NULL UNIQUE,
    password_hash VARCHAR(255)        NOT NULL,          -- bcrypt hash, NEVER plain text
    phone         VARCHAR(30)         DEFAULT NULL,
    gender        ENUM('male','female','other') DEFAULT NULL,
    age           TINYINT UNSIGNED    DEFAULT NULL,
    district      VARCHAR(100)        DEFAULT NULL,
    ward          VARCHAR(100)        DEFAULT NULL,
    village       VARCHAR(100)        DEFAULT NULL,
    tier          ENUM('regular','premium') NOT NULL DEFAULT 'regular',
    is_active     BOOLEAN             NOT NULL DEFAULT TRUE,
    created_at    DATETIME            NOT NULL DEFAULT CURRENT_TIMESTAMP,
    updated_at    DATETIME            NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,

    -- Indexes for fast lookups at scale
    INDEX idx_email      (email),
    INDEX idx_tier       (tier),
    INDEX idx_created_at (created_at)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;


-- ----------------------------------------------------------------
-- TABLE 2: refresh_tokens
-- Stores JWT refresh tokens so users can stay logged in.
-- Separate table = we can invalidate one device without logging
-- out all devices (important for 1000+ users on multiple devices).
-- ----------------------------------------------------------------
CREATE TABLE IF NOT EXISTS refresh_tokens (
    id          INT UNSIGNED AUTO_INCREMENT PRIMARY KEY,
    user_id     INT UNSIGNED    NOT NULL,
    token_hash  VARCHAR(255)    NOT NULL UNIQUE,   -- hashed token, not raw
    device_info VARCHAR(255)    DEFAULT NULL,       -- optional: "Chrome on Windows"
    expires_at  DATETIME        NOT NULL,
    created_at  DATETIME        NOT NULL DEFAULT CURRENT_TIMESTAMP,

    FOREIGN KEY (user_id) REFERENCES users(id) ON DELETE CASCADE,
    INDEX idx_user_id   (user_id),
    INDEX idx_expires   (expires_at)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;


-- ----------------------------------------------------------------
-- TABLE 3: advisory_sessions
-- Every time a Premium user runs a prediction, we save one row
-- here. This is their "history" — they can look back at past
-- reports and track how their thinking has evolved over time.
-- ----------------------------------------------------------------
CREATE TABLE IF NOT EXISTS advisory_sessions (
    id              INT UNSIGNED AUTO_INCREMENT PRIMARY KEY,
    user_id         INT UNSIGNED    NOT NULL,
    path_type       ENUM('A','B')   NOT NULL,          -- A = has idea, B = no idea
    
    -- Inputs the user provided
    business_idea   VARCHAR(255)    DEFAULT NULL,       -- free-text description they typed
    district        VARCHAR(100)    NOT NULL,
    ward            VARCHAR(100)    DEFAULT NULL,
    village         VARCHAR(100)    DEFAULT NULL,
    capital_tzs     DECIMAL(15,2)   DEFAULT NULL,
    age_at_query    TINYINT UNSIGNED DEFAULT NULL,
    gender          ENUM('male','female','other') DEFAULT NULL,
    isic_code       SMALLINT UNSIGNED DEFAULT NULL,     -- Path A only

    -- What the model returned (stored as JSON — flexible, future-proof)
    -- JSON type is supported in MySQL 5.7.8+
    result_json     JSON            NOT NULL,

    -- Quick-access columns (pulled from result_json) for dashboard queries
    -- without having to parse JSON every time
    success_chance  ENUM('Low','Medium','High') DEFAULT NULL,  -- Path A
    monthly_profit  DECIMAL(15,2)   DEFAULT NULL,
    roi_percent     DECIMAL(8,2)    DEFAULT NULL,
    breakeven_months DECIMAL(6,1)   DEFAULT NULL,

    created_at      DATETIME        NOT NULL DEFAULT CURRENT_TIMESTAMP,

    FOREIGN KEY (user_id) REFERENCES users(id) ON DELETE CASCADE,
    INDEX idx_user_id    (user_id),
    INDEX idx_path_type  (path_type),
    INDEX idx_created_at (created_at),
    INDEX idx_success    (success_chance)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;


-- ----------------------------------------------------------------
-- TABLE 4: payments
-- Tracks when users upgrade to Premium (and any future billing).
-- Even if you use a payment gateway (M-Pesa, Stripe), store a
-- local record so you can verify Premium status without an
-- external API call on every login.
-- ----------------------------------------------------------------
CREATE TABLE IF NOT EXISTS payments (
    id              INT UNSIGNED AUTO_INCREMENT PRIMARY KEY,
    user_id         INT UNSIGNED    NOT NULL,
    amount_tzs      DECIMAL(12,2)   NOT NULL,
    currency        VARCHAR(10)     NOT NULL DEFAULT 'TZS',
    payment_method  VARCHAR(50)     DEFAULT NULL,       -- e.g. 'mpesa', 'card', 'manual'
    reference_no    VARCHAR(150)    DEFAULT NULL UNIQUE, -- gateway transaction ID
    status          ENUM('pending','completed','failed','refunded') NOT NULL DEFAULT 'pending',
    paid_at         DATETIME        DEFAULT NULL,
    created_at      DATETIME        NOT NULL DEFAULT CURRENT_TIMESTAMP,

    FOREIGN KEY (user_id) REFERENCES users(id) ON DELETE CASCADE,
    INDEX idx_user_id  (user_id),
    INDEX idx_status   (status),
    INDEX idx_paid_at  (paid_at)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;


-- ----------------------------------------------------------------
-- TABLE 5: login_events
-- A log of every login attempt (successful AND failed), every
-- registration, and every logout — so you can see real activity on
-- the app as it happens, just by querying this table, e.g.:
--
--   -- who's logged in in the last 15 minutes
--   SELECT * FROM login_events
--   WHERE event_type = 'login_success' AND created_at > NOW() - INTERVAL 15 MINUTE
--   ORDER BY created_at DESC;
--
--   -- failed login attempts in the last hour (security check)
--   SELECT email_attempted, COUNT(*) as attempts, MAX(created_at) as last_attempt
--   FROM login_events
--   WHERE event_type = 'login_failed' AND created_at > NOW() - INTERVAL 1 HOUR
--   GROUP BY email_attempted ORDER BY attempts DESC;
--
-- user_id is NULLABLE on purpose: a failed login for an email that
-- isn't even a registered user (typo, or someone probing emails)
-- still gets logged, but there's no real user_id to attach it to.
-- ----------------------------------------------------------------
CREATE TABLE IF NOT EXISTS login_events (
    id              BIGINT UNSIGNED AUTO_INCREMENT PRIMARY KEY,
    user_id         INT UNSIGNED    DEFAULT NULL,       -- NULL if email didn't match any account
    email_attempted VARCHAR(255)    DEFAULT NULL,       -- what was typed, even if it failed
    event_type      ENUM('login_success','login_failed','register','logout') NOT NULL,
    fail_reason     VARCHAR(100)    DEFAULT NULL,       -- e.g. 'invalid_password', 'unknown_email', 'account_deactivated'
    tier_at_event   ENUM('regular','premium') DEFAULT NULL,  -- snapshot of tier at the moment of this event
    ip_address      VARCHAR(45)     DEFAULT NULL,       -- IPv4 or IPv6
    user_agent      VARCHAR(255)    DEFAULT NULL,       -- browser/device string from the request
    created_at      DATETIME        NOT NULL DEFAULT CURRENT_TIMESTAMP,

    FOREIGN KEY (user_id) REFERENCES users(id) ON DELETE SET NULL,
    INDEX idx_user_id    (user_id),
    INDEX idx_event_type (event_type),
    INDEX idx_created_at (created_at),
    INDEX idx_email      (email_attempted)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;


-- ----------------------------------------------------------------
-- VERIFY: show all created tables
-- ----------------------------------------------------------------



-- ===== migrations/06_funding_and_experience.sql =====
-- 06_funding_and_experience.sql
-- Adds funding-type context and prior-business-experience capture to
-- advisory_sessions, so recommendations can be weighted by real
-- entrepreneurial history and loan-seeking users get a risk tier.

-- One change per statement: TiDB cannot add a column and an index on that new
-- column inside the same ALTER (MySQL can), so each is its own statement.
ALTER TABLE advisory_sessions
    ADD COLUMN funding_type ENUM('personal', 'loan', 'expansion') DEFAULT NULL
        AFTER capital_tzs;

-- prior_experience shape: [{"isic_detailed": 4711, "years": 3, "still_active": true}, ...]
ALTER TABLE advisory_sessions
    ADD COLUMN prior_experience JSON DEFAULT NULL
        AFTER funding_type;

ALTER TABLE advisory_sessions
    ADD COLUMN risk_tier ENUM('Low', 'Medium', 'High') DEFAULT NULL
        AFTER success_chance;

ALTER TABLE advisory_sessions
    ADD INDEX idx_funding_type (funding_type);


-- ===== migrations/07_microfinance_institutions.sql =====
-- 07_microfinance_institutions.sql
-- Reference table of microfinance institutions / SME-lending banks
-- operating in Dar es Salaam. Seeded once; update via admin as terms
-- change (rates/eligibility shift over time — don't treat as static
-- forever). This is REFERENCE DATA shown to users considering a loan,
-- not a live rates feed.

CREATE TABLE IF NOT EXISTS microfinance_institutions (
    id                  INT UNSIGNED AUTO_INCREMENT PRIMARY KEY,
    name                VARCHAR(150)  NOT NULL,
    type                ENUM('bank', 'microfinance', 'sacco', 'digital_lender') NOT NULL,
    min_loan_tzs        DECIMAL(15,2) DEFAULT NULL,
    max_loan_tzs        DECIMAL(15,2) DEFAULT NULL,
    typical_interest_note VARCHAR(255) DEFAULT NULL,
    eligibility_summary TEXT          NOT NULL,
    website             VARCHAR(255)  DEFAULT NULL,
    suited_risk_tiers   SET('Low','Medium','High') DEFAULT 'Low,Medium,High',
    active              BOOLEAN       DEFAULT TRUE,
    last_verified       DATE          DEFAULT NULL,
    created_at          DATETIME      NOT NULL DEFAULT CURRENT_TIMESTAMP,
    INDEX idx_type (type),
    INDEX idx_active (active)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;


-- ===== migrations/08_microfinance_eligibility_sw.sql =====
-- 08_microfinance_eligibility_sw.sql
-- Adds a Swahili translation column for eligibility_summary, so the
-- microfinance/bank recommendation list can render in Swahili when
-- the site is in Swahili mode. Nullable — if a row has no Swahili
-- translation yet, the route falls back to the English summary
-- rather than showing blank text.

ALTER TABLE microfinance_institutions
  ADD COLUMN eligibility_summary_sw TEXT DEFAULT NULL AFTER eligibility_summary;


-- ===== migrations/09_recommendation_frequency.sql =====
-- 09_recommendation_frequency.sql
-- Tracks how often each activity gets recommended in Path B results,
-- system-wide (not per-user), so the same handful of "obviously good"
-- businesses don't dominate everyone's results forever. The backend
-- queries recent counts before calling the model, passes them in as a
-- soft ranking penalty (frequency_penalty_isic), then logs the
-- activities actually shown after the response comes back.
--
-- Deliberately a simple event log, not a running counter: querying
-- "count in the last N days" from raw events is easy to reason about
-- and easy to change the window on later without a migration.

CREATE TABLE IF NOT EXISTS recommendation_events (
    id             BIGINT UNSIGNED AUTO_INCREMENT PRIMARY KEY,
    isic_detailed  INT UNSIGNED NOT NULL,
    district       VARCHAR(100) DEFAULT NULL,
    recommended_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
    INDEX idx_isic_time (isic_detailed, recommended_at),
    INDEX idx_time (recommended_at)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- Housekeeping note (not automated here — run periodically, e.g. via a
-- cron job or manual maintenance): old rows beyond the scoring window
-- are safe to delete since only recent counts matter for the penalty.
--   DELETE FROM recommendation_events WHERE recommended_at < NOW() - INTERVAL 30 DAY;


-- ===== migrations/10_password_resets.sql =====
-- 10_password_resets.sql
-- Supports both password-reset methods offered on the login screen:
--   method = 'link'  -> code_hash stores a hashed reset TOKEN (used in a URL)
--   method = 'otp'   -> code_hash stores a hashed 6-digit OTP
-- Only one active (unused, unexpired) row is meaningful per user at a time;
-- requesting a new reset does not delete old rows, it just makes them
-- irrelevant once a newer one is created (older ones simply expire/are unused).

CREATE TABLE IF NOT EXISTS password_resets (
    id          BIGINT UNSIGNED AUTO_INCREMENT PRIMARY KEY,
    user_id     INT UNSIGNED            NOT NULL,
    method      ENUM('link','otp')      NOT NULL,
    code_hash   VARCHAR(255)            NOT NULL,
    expires_at  DATETIME                NOT NULL,
    used_at     DATETIME                DEFAULT NULL,
    ip_address  VARCHAR(45)             DEFAULT NULL,
    created_at  DATETIME                NOT NULL DEFAULT CURRENT_TIMESTAMP,
    FOREIGN KEY (user_id) REFERENCES users(id) ON DELETE CASCADE,
    INDEX idx_user_id    (user_id),
    INDEX idx_expires_at (expires_at)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;


-- ===== migrations/11_password_resets_channel.sql =====
-- 11_password_resets_channel.sql
-- Adds a `channel` column so a password_resets row can represent:
--   method='link', channel='email'          -> emailed reset link
--   method='otp',  channel='email'          -> 6-digit code emailed
--   method='otp',  channel='sms'            -> 6-digit code texted to +255 number
-- Existing rows (all email, pre-dating this migration) default to 'email'.

ALTER TABLE password_resets
    ADD COLUMN channel ENUM('email','sms') NOT NULL DEFAULT 'email' AFTER method;

ALTER TABLE password_resets
    ADD INDEX idx_channel (channel);


-- ===== migrations/12_terms_consent.sql =====
-- 12_terms_consent.sql
-- Records consent at sign-up, per Tanzania's Personal Data Protection
-- Act, 2022 (PDPA), which requires consent to be specific, informed,
-- and freely given, and requires being able to show that consent was
-- actually obtained (not just assumed).
--
--   terms_accepted_at  — when the person accepted the Terms of Service
--                         and Privacy Policy. NULL means never recorded
--                         (only possible for accounts created before
--                         this migration ran — new registrations always
--                         set this, since the backend now rejects
--                         registration without terms_accepted=true).
--   marketing_opt_in    — separate, optional consent for non-essential
--                         communications (tips/updates emails). Kept
--                         apart from terms_accepted_at on purpose: PDPA
--                         consent should be specific to its purpose,
--                         and bundling "use the service" consent with
--                         "send me marketing" consent is exactly the
--                         kind of non-freely-given consent the Act
--                         disfavours.

ALTER TABLE users
    ADD COLUMN terms_accepted_at DATETIME     DEFAULT NULL AFTER tier;

ALTER TABLE users
    ADD COLUMN marketing_opt_in  BOOLEAN      NOT NULL DEFAULT FALSE AFTER terms_accepted_at;


-- ===== migrations/13_audit_log.sql =====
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


-- ===== migrations/seed_microfinance_institutions.sql =====
-- seed_microfinance_institutions.sql
-- Run AFTER 07_microfinance_institutions.sql
-- Sourced from each institution's own site (checked July 2026). Loan
-- ranges/eligibility notes are the institutions' OWN stated terms,
-- paraphrased — not invented. Re-verify before your presentation and
-- again periodically after launch (add last_verified date).
-- Sources: nmbbank.co.tz, crdbbank.co.tz, accessmfb.co.tz (Access/Selcom
-- Microfinance Bank), self.go.tz (SELF Microfinance Fund, government-
-- owned), BOT Tier 2 MFI register (bot.go.tz), tanzania.asa-international.com,
-- zoomtanzania.net microfinance directory.

INSERT INTO microfinance_institutions
(name, type, min_loan_tzs, max_loan_tzs, typical_interest_note, eligibility_summary, website, suited_risk_tiers, last_verified)
VALUES

('CRDB Bank — SME/MSE Loans', 'bank', NULL, NULL,
 'Varies by product (working capital, asset finance, invoice/LPO discounting); ask branch for current rate.',
 'Requires opening a CRDB Business (BIDII/HODARI) account. Different products for different needs: working capital, asset financing, invoice/purchase-order discounting. Good track record and account conduct history strengthens the application; some products need prior successfully completed contracts.',
 'https://crdbbank.co.tz/en/for-business/business-loans/sme-loan', 'Medium,High', '2026-07-10'),

('NMB Bank — SME Loans', 'bank', NULL, NULL,
 'Varies by product; flexible installment terms for irregular cash flow businesses.',
 'Applicant must show a proper record-keeping system and demonstrate the business operates profitably. Business must be located within an area served by an NMB branch. SMEs can graduate to corporate loans over time.',
 'https://www.nmbbank.co.tz/business-banking/business-banking/sme-loans', 'Medium,High', '2026-07-10'),

('NMB Bank — MSE Loans', 'bank', NULL, NULL,
 'Repayment period up to 24 months, structured around micro/small business cash flow.',
 'Same core requirements as SME loans but sized for micro and small enterprises. Loan can be used for any officially licensed business purpose. Large existing branch/agent network makes this broadly accessible in Dar es Salaam.',
 'https://www.nmbbank.co.tz/business-banking/business-banking/mse-loans', 'Low,Medium', '2026-07-10'),

('Selcom Microfinance Bank (formerly Access Microfinance Bank Tanzania) — SME Loans', 'microfinance', 35000001, NULL,
 'Interest paid only; institution states no hidden fees or commissions.',
 'No audited financial statements required. No prior relationship with the bank required. Flexible collateral (household goods, business equipment, stock, vehicles, real estate). Demonstrating any prior borrowing/banking history helps but is not mandatory.',
 'https://www.accessmfb.co.tz/sme-loans/', 'Medium,High', '2026-07-10'),

('Selcom Microfinance Bank — Micro Loans (Jisoti/Selcom Pesa)', 'digital_lender', 500000, 35000000,
 'Higher amounts available to repeat borrowers with strong repayment history.',
 'Applied for via Selcom Pesa mobile money account using 3 months of mobile-money statements (M-Pesa, Airtel Money, Mix by Yas, Halotel, AzamPesa). Any outstanding loan must be repaid before a new one is issued.',
 'https://www.smfb.co.tz/', 'Low,Medium', '2026-07-10'),

('SELF Microfinance Fund (government-owned)', 'microfinance', NULL, NULL,
 'Positioned as an affordable-financing option; specific rates vary by loan product.',
 'A Ministry of Finance-owned institution supporting MSMEs, agribusiness, and individual entrepreneurs, often through partner SACCOS, community banks, and microfinance institutions rather than direct lending alone. Offers sector-specific products (agriculture, clean energy, MSME working capital, youth enterprise).',
 'https://www.self.go.tz/', 'Low,Medium', '2026-07-10'),

('ASA Microfinance Tanzania', 'microfinance', NULL, NULL,
 'Group-lending model; rates vary by branch/product.',
 'Focused on low-income, primarily female business owners. Uses individual lending via client groups, without joint liability — good fit for very early-stage or informal traders needing small amounts to start or grow.',
 'https://tanzania.asa-international.com/', 'Low', '2026-07-10'),

('FINCA Tanzania', 'microfinance', NULL, NULL, NULL,
 'Long-established (since 1998) microfinance institution focused on financial inclusion; serves individual and group borrowers, including youth-focused programs run with development partners.',
 NULL, 'Low,Medium', '2026-07-10'),

('BRAC Tanzania Microfinance', 'microfinance', NULL, NULL, NULL,
 'International microfinance NGO/network with a Tanzania presence; typically serves group-based borrowers and very small enterprises.',
 NULL, 'Low', '2026-07-10'),

('PRIDE Tanzania', 'microfinance', NULL, NULL, NULL,
 'One of Tanzania''s longest-running domestic microfinance institutions, historically serving small and micro entrepreneurs through group-based lending.',
 NULL, 'Low,Medium', '2026-07-10'),

('Platinum Credit Limited', 'digital_lender', NULL, NULL, NULL,
 'Specializes in fast, accessible loans primarily for salaried/civil-service individuals rather than unregistered businesses — best fit for an applicant with formal employment income alongside a side business.',
 NULL, 'Low,Medium', '2026-07-10'),

('Watu Africa (asset financing)', 'digital_lender', NULL, NULL, NULL,
 'Asset-financing focus (e.g. motorcycles/vehicles) rather than general working capital — a strong fit specifically for boda-boda/transport business ideas.',
 NULL, 'Low,Medium', '2026-07-10'),

('AML Finance Limited', 'microfinance', NULL, NULL, NULL,
 'Non-deposit-taking lender focused on SME loans; a Tier 2 provider under BOT''s microfinance register.',
 NULL, 'Medium', '2026-07-10'),

('Hope Microcredit Ltd', 'microfinance', NULL, NULL, NULL,
 'Small-business-focused microcredit provider based in Tanzania.',
 NULL, 'Low,Medium', '2026-07-10'),

('Booster Microfinance Co. Limited', 'microfinance', NULL, NULL, NULL,
 'BOT-licensed Tier 2 microfinance provider with a branch presence in Dar es Salaam (Mikocheni ward, Kinondoni district).',
 NULL, 'Low,Medium', '2026-07-10'),

('Dream Big Microfinance (T) Limited', 'microfinance', NULL, NULL, NULL,
 'Provides loans aimed at small entrepreneurs to grow existing business capital (working-capital focus, not typically first-time startup capital).',
 NULL, 'Medium', '2026-07-10');



-- ===== migrations/seed_microfinance_institutions_sw.sql =====
-- seed_microfinance_institutions_sw.sql
-- Run AFTER 08_microfinance_eligibility_sw.sql and the original
-- seed_microfinance_institutions.sql.
--
-- Swahili translations of each institution's eligibility_summary,
-- matched by exact name. These are direct, faithful translations of
-- the English terms already sourced from each institution's own
-- site — not new claims. Same disclaimer as the English seed
-- applies: re-verify before presenting, and periodically after
-- launch, since loan terms/eligibility can shift.

UPDATE microfinance_institutions SET eligibility_summary_sw =
  'Inahitaji kufungua akaunti ya CRDB Business (BIDII/HODARI). Kuna bidhaa tofauti kwa mahitaji tofauti: mtaji wa uendeshaji, ufadhili wa mali, na upunguzaji wa ankara/oda za manunuzi. Historia nzuri ya uendeshaji wa akaunti huimarisha maombi; baadhi ya bidhaa zinahitaji mikataba iliyokamilika kwa mafanikio hapo awali.'
  WHERE name = 'CRDB Bank — SME/MSE Loans';

UPDATE microfinance_institutions SET eligibility_summary_sw =
  'Mwombaji lazima aonyeshe mfumo mzuri wa kutunza kumbukumbu na kudhihirisha kuwa biashara inaendeshwa kwa faida. Biashara lazima iwe katika eneo linalohudumiwa na tawi la NMB. Wafanyabiashara wadogo na wa kati wanaweza kupanda hadi mikopo ya makampuni makubwa baada ya muda.'
  WHERE name = 'NMB Bank — SME Loans';

UPDATE microfinance_institutions SET eligibility_summary_sw =
  'Masharti ya msingi yanafanana na mikopo ya SME lakini kwa kiwango cha biashara ndogo na ndogo sana. Mkopo unaweza kutumika kwa kusudi lolote la biashara iliyosajiliwa rasmi. Mtandao mkubwa wa matawi/mawakala uliopo unafanya huduma hii kupatikana kwa urahisi Dar es Salaam.'
  WHERE name = 'NMB Bank — MSE Loans';

UPDATE microfinance_institutions SET eligibility_summary_sw =
  'Hakuna hitaji la taarifa za fedha zilizokaguliwa. Hakuna uhusiano wa awali na benki unaohitajika. Dhamana rahisi (vifaa vya nyumbani, vifaa vya biashara, bidhaa za stoo, magari, mali isiyohamishika). Kuonyesha historia yoyote ya awali ya kukopa/kibenki husaidia lakini si lazima.'
  WHERE name = 'Selcom Microfinance Bank (formerly Access Microfinance Bank Tanzania) — SME Loans';

UPDATE microfinance_institutions SET eligibility_summary_sw =
  'Inaombwa kupitia akaunti ya simu ya Selcom Pesa ukitumia taarifa za miezi 3 za pesa za simu (M-Pesa, Airtel Money, Mix by Yas, Halotel, AzamPesa). Mkopo wowote uliopo lazima ulipwe kabla ya mpya kutolewa.'
  WHERE name = 'Selcom Microfinance Bank — Micro Loans (Jisoti/Selcom Pesa)';

UPDATE microfinance_institutions SET eligibility_summary_sw =
  'Taasisi inayomilikiwa na Wizara ya Fedha inayosaidia wafanyabiashara wadogo na wa kati, kilimo-biashara, na wajasiriamali binafsi, mara nyingi kupitia SACCOS washirika, benki za jamii, na taasisi za mikopo midogo badala ya kukopesha moja kwa moja pekee. Inatoa bidhaa maalum kwa sekta (kilimo, nishati safi, mtaji wa uendeshaji wa MSME, biashara za vijana).'
  WHERE name = 'SELF Microfinance Fund (government-owned)';

UPDATE microfinance_institutions SET eligibility_summary_sw =
  'Inalenga wamiliki wa biashara wenye kipato cha chini, hasa wanawake. Inatumia mikopo ya mtu binafsi kupitia vikundi vya wateja, bila dhamana ya pamoja — inafaa hasa kwa wafanyabiashara wa awali kabisa au wasio rasmi wanaohitaji kiasi kidogo kuanzisha au kukuza biashara.'
  WHERE name = 'ASA Microfinance Tanzania';

UPDATE microfinance_institutions SET eligibility_summary_sw =
  'Taasisi ya mikopo midogo iliyoanzishwa tangu 1998, inayolenga ujumuishaji wa kifedha; inahudumia wakopaji binafsi na wa kikundi, ikiwemo mipango inayolenga vijana inayoendeshwa na washirika wa maendeleo.'
  WHERE name = 'FINCA Tanzania';

UPDATE microfinance_institutions SET eligibility_summary_sw =
  'Mtandao/shirika la kimataifa la mikopo midogo lenye uwepo Tanzania; kwa kawaida inahudumia wakopaji wa kikundi na biashara ndogo sana.'
  WHERE name = 'BRAC Tanzania Microfinance';

UPDATE microfinance_institutions SET eligibility_summary_sw =
  'Mojawapo ya taasisi za mikopo midogo za muda mrefu zaidi nchini, kihistoria ikihudumia wajasiriamali wadogo na wadogo sana kupitia mikopo ya kikundi.'
  WHERE name = 'PRIDE Tanzania';

UPDATE microfinance_institutions SET eligibility_summary_sw =
  'Inajikita katika mikopo ya haraka, inayopatikana kwa urahisi hasa kwa watu wenye ajira/mishahara badala ya biashara zisizosajiliwa — inafaa zaidi kwa mwombaji mwenye kipato cha ajira rasmi pamoja na biashara ya ziada.'
  WHERE name = 'Platinum Credit Limited';

UPDATE microfinance_institutions SET eligibility_summary_sw =
  'Inajikita katika ufadhili wa mali (mfano pikipiki/magari) badala ya mtaji wa jumla wa uendeshaji — inafaa zaidi kwa mawazo ya biashara ya bodaboda/usafiri.'
  WHERE name = 'Watu Africa (asset financing)';

UPDATE microfinance_institutions SET eligibility_summary_sw =
  'Mkopeshaji asiyepokea amana, anayejikita katika mikopo ya SME; mtoa huduma wa Tier 2 chini ya orodha ya mikopo midogo ya BOT.'
  WHERE name = 'AML Finance Limited';

UPDATE microfinance_institutions SET eligibility_summary_sw =
  'Mtoa huduma wa mikopo midogo inayolenga biashara ndogo, aliyeko Tanzania.'
  WHERE name = 'Hope Microcredit Ltd';

UPDATE microfinance_institutions SET eligibility_summary_sw =
  'Mtoa huduma wa mikopo midogo aliyeidhinishwa na BOT (Tier 2) mwenye tawi Dar es Salaam (kata ya Mikocheni, wilaya ya Kinondoni).'
  WHERE name = 'Booster Microfinance Co. Limited';

UPDATE microfinance_institutions SET eligibility_summary_sw =
  'Hutoa mikopo inayolenga wajasiriamali wadogo kukuza mtaji wa biashara iliyopo (inajikita katika mtaji wa uendeshaji, si kawaida mtaji wa kuanzisha biashara mpya).'
  WHERE name = 'Dream Big Microfinance (T) Limited';

-- ===== migrations/14_street_insights.sql =====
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

-- =====================================================================
-- Payment Gateway (Razorpay-style simulation) - MySQL 8.0.16+ schema
-- Place at: src/main/resources/db/migration/V1__init_schema.sql
-- Conventions:
--   * Money is BIGINT in the smallest unit (paise). Never float/double.
--   * Internal IDs are BIGINT AUTO_INCREMENT; APIs expose public_id
--     strings (order_xxx, pay_xxx).
--   * Status columns are VARCHAR + CHECK (works cleanly with
--     @Enumerated(EnumType.STRING) in Hibernate).
--   * `version` columns enable JPA optimistic locking (@Version).
--   * All timestamps are stored in UTC.
-- =====================================================================

-- ---------- merchants ----------
CREATE TABLE merchants (
                           id             BIGINT AUTO_INCREMENT PRIMARY KEY,
                           business_name  VARCHAR(150) NOT NULL,
                           email          VARCHAR(255) NOT NULL,
                           password_hash  VARCHAR(100) NOT NULL,                    -- BCrypt
                           status         VARCHAR(20)  NOT NULL DEFAULT 'ACTIVE',
                           fee_bps        INT          NOT NULL DEFAULT 200,        -- 200 bps = 2.00% platform fee
                           created_at     DATETIME(6)  NOT NULL DEFAULT CURRENT_TIMESTAMP(6),
                           updated_at     DATETIME(6)  NOT NULL DEFAULT CURRENT_TIMESTAMP(6) ON UPDATE CURRENT_TIMESTAMP(6),
                           version        BIGINT       NOT NULL DEFAULT 0,
                           CONSTRAINT uq_merchants_email UNIQUE (email),
                           CONSTRAINT chk_merchant_status CHECK (status IN ('ACTIVE','SUSPENDED')),
                           CONSTRAINT chk_fee_bps CHECK (fee_bps BETWEEN 0 AND 10000)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- ---------- api_keys ----------
-- key_id is public (e.g. key_test_xxx). Secret is shown once; only the hash is stored.
CREATE TABLE api_keys (
                          id            BIGINT AUTO_INCREMENT PRIMARY KEY,
                          merchant_id   BIGINT       NOT NULL,
                          key_id        VARCHAR(40)  NOT NULL,
                          secret_hash   VARCHAR(100) NOT NULL,
                          mode          VARCHAR(10)  NOT NULL DEFAULT 'TEST',
                          active        BOOLEAN      NOT NULL DEFAULT TRUE,
                          last_used_at  DATETIME(6),
                          created_at    DATETIME(6)  NOT NULL DEFAULT CURRENT_TIMESTAMP(6),
                          revoked_at    DATETIME(6),
                          CONSTRAINT uq_api_keys_key_id UNIQUE (key_id),
                          CONSTRAINT fk_api_keys_merchant FOREIGN KEY (merchant_id) REFERENCES merchants(id) ON DELETE CASCADE,
                          CONSTRAINT chk_key_mode CHECK (mode IN ('TEST','LIVE'))
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;
CREATE INDEX idx_api_keys_merchant ON api_keys(merchant_id);

-- ---------- orders ----------
CREATE TABLE orders (
                        id            BIGINT AUTO_INCREMENT PRIMARY KEY,
                        public_id     VARCHAR(40)  NOT NULL,                     -- order_xxxxxxxx
                        merchant_id   BIGINT       NOT NULL,
                        amount        BIGINT       NOT NULL,
                        currency      CHAR(3)      NOT NULL DEFAULT 'INR',
                        receipt       VARCHAR(100),                              -- merchant's own reference
                        status        VARCHAR(20)  NOT NULL DEFAULT 'CREATED',
                        amount_paid   BIGINT       NOT NULL DEFAULT 0,
                        attempts      INT          NOT NULL DEFAULT 0,
                        notes         JSON,
                        expires_at    DATETIME(6),
                        created_at    DATETIME(6)  NOT NULL DEFAULT CURRENT_TIMESTAMP(6),
                        updated_at    DATETIME(6)  NOT NULL DEFAULT CURRENT_TIMESTAMP(6) ON UPDATE CURRENT_TIMESTAMP(6),
                        version       BIGINT       NOT NULL DEFAULT 0,
                        CONSTRAINT uq_orders_public_id UNIQUE (public_id),
                        CONSTRAINT uq_order_receipt UNIQUE (merchant_id, receipt),
                        CONSTRAINT fk_orders_merchant FOREIGN KEY (merchant_id) REFERENCES merchants(id),
                        CONSTRAINT chk_order_status CHECK (status IN ('CREATED','ATTEMPTED','PAID','EXPIRED')),
                        CONSTRAINT chk_order_amount CHECK (amount >= 100),                -- min Rs 1.00
                        CONSTRAINT chk_order_paid   CHECK (amount_paid >= 0 AND amount_paid <= amount)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;
CREATE INDEX idx_orders_merchant_created ON orders(merchant_id, created_at);
CREATE INDEX idx_orders_status ON orders(status);

-- ---------- payments ----------
CREATE TABLE payments (
                          id               BIGINT AUTO_INCREMENT PRIMARY KEY,
                          public_id        VARCHAR(40)  NOT NULL,                  -- pay_xxxxxxxx
                          order_id         BIGINT       NOT NULL,
                          merchant_id      BIGINT       NOT NULL,
                          amount           BIGINT       NOT NULL,
                          currency         CHAR(3)      NOT NULL DEFAULT 'INR',
                          method           VARCHAR(20)  NOT NULL,
                          status           VARCHAR(30)  NOT NULL DEFAULT 'CREATED',
    -- method details: only masked/test data. NEVER store full PAN or CVV.
                          card_last4       CHAR(4),
                          card_network     VARCHAR(20),
                          upi_vpa          VARCHAR(100),
                          bank_code        VARCHAR(20),
    -- simulated bank response
                          bank_reference   VARCHAR(60),
                          error_code       VARCHAR(40),
                          error_message    VARCHAR(255),
    -- money breakdown (filled at capture)
                          fee_amount       BIGINT       NOT NULL DEFAULT 0,
                          tax_amount       BIGINT       NOT NULL DEFAULT 0,        -- GST on fee
                          amount_refunded  BIGINT       NOT NULL DEFAULT 0,
                          captured_at      DATETIME(6),
                          created_at       DATETIME(6)  NOT NULL DEFAULT CURRENT_TIMESTAMP(6),
                          updated_at       DATETIME(6)  NOT NULL DEFAULT CURRENT_TIMESTAMP(6) ON UPDATE CURRENT_TIMESTAMP(6),
                          version          BIGINT       NOT NULL DEFAULT 0,        -- optimistic locking
    -- Generated column: equals order_id only while CAPTURED, else NULL.
    -- A UNIQUE index on it = "at most one captured payment per order"
    -- (MySQL has no partial indexes; this is the standard workaround).
                          captured_order_id BIGINT GENERATED ALWAYS AS (IF(status = 'CAPTURED', order_id, NULL)) VIRTUAL,
                          CONSTRAINT uq_payments_public_id UNIQUE (public_id),
                          CONSTRAINT uq_one_captured_payment_per_order UNIQUE (captured_order_id),
                          CONSTRAINT fk_payments_order    FOREIGN KEY (order_id)    REFERENCES orders(id),
                          CONSTRAINT fk_payments_merchant FOREIGN KEY (merchant_id) REFERENCES merchants(id),
                          CONSTRAINT chk_pay_status CHECK (status IN ('CREATED','AUTHORIZED','CAPTURED','FAILED','REFUNDED','PARTIALLY_REFUNDED')),
                          CONSTRAINT chk_pay_method CHECK (method IN ('CARD','UPI','NETBANKING','WALLET')),
                          CONSTRAINT chk_pay_amount CHECK (amount > 0),
                          CONSTRAINT chk_pay_refunded CHECK (amount_refunded >= 0 AND amount_refunded <= amount)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;
CREATE INDEX idx_payments_order ON payments(order_id);
CREATE INDEX idx_payments_merchant_created ON payments(merchant_id, created_at);
CREATE INDEX idx_payments_status ON payments(status);

-- ---------- refunds ----------
CREATE TABLE refunds (
                         id            BIGINT AUTO_INCREMENT PRIMARY KEY,
                         public_id     VARCHAR(40)  NOT NULL,                     -- rfnd_xxxxxxxx
                         payment_id    BIGINT       NOT NULL,
                         merchant_id   BIGINT       NOT NULL,
                         amount        BIGINT       NOT NULL,
                         status        VARCHAR(20)  NOT NULL DEFAULT 'PENDING',
                         reason        VARCHAR(255),
                         created_at    DATETIME(6)  NOT NULL DEFAULT CURRENT_TIMESTAMP(6),
                         processed_at  DATETIME(6),
                         version       BIGINT       NOT NULL DEFAULT 0,
                         CONSTRAINT uq_refunds_public_id UNIQUE (public_id),
                         CONSTRAINT fk_refunds_payment  FOREIGN KEY (payment_id)  REFERENCES payments(id),
                         CONSTRAINT fk_refunds_merchant FOREIGN KEY (merchant_id) REFERENCES merchants(id),
                         CONSTRAINT chk_refund_status CHECK (status IN ('PENDING','PROCESSED','FAILED')),
                         CONSTRAINT chk_refund_amount CHECK (amount > 0)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;
CREATE INDEX idx_refunds_payment ON refunds(payment_id);

-- ---------- idempotency_keys ----------
CREATE TABLE idempotency_keys (
                                  id               BIGINT AUTO_INCREMENT PRIMARY KEY,
                                  merchant_id      BIGINT       NOT NULL,
                                  idem_key         VARCHAR(100) NOT NULL,
                                  request_hash     CHAR(64)     NOT NULL,                  -- SHA-256 of method+path+body
                                  response_status  INT,
                                  response_body    JSON,
                                  locked_at        DATETIME(6),                            -- request in flight
                                  created_at       DATETIME(6)  NOT NULL DEFAULT CURRENT_TIMESTAMP(6),
                                  expires_at       DATETIME(6)  NOT NULL DEFAULT (CURRENT_TIMESTAMP(6) + INTERVAL 24 HOUR),
                                  CONSTRAINT uq_idem UNIQUE (merchant_id, idem_key),
                                  CONSTRAINT fk_idem_merchant FOREIGN KEY (merchant_id) REFERENCES merchants(id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- ---------- double-entry ledger ----------
CREATE TABLE ledger_accounts (
                                 id           BIGINT AUTO_INCREMENT PRIMARY KEY,
                                 merchant_id  BIGINT       NULL,                          -- NULL = platform-level account
                                 type         VARCHAR(30)  NOT NULL,
                                 currency     CHAR(3)      NOT NULL DEFAULT 'INR',
                                 created_at   DATETIME(6)  NOT NULL DEFAULT CURRENT_TIMESTAMP(6),
    -- MySQL UNIQUE allows many NULLs, so platform accounts need this helper
    -- column to stay unique (0 stands in for "no merchant").
                                 merchant_key BIGINT GENERATED ALWAYS AS (IFNULL(merchant_id, 0)) VIRTUAL,
                                 CONSTRAINT uq_ledger_account UNIQUE (merchant_key, type, currency),
                                 CONSTRAINT fk_ledger_acct_merchant FOREIGN KEY (merchant_id) REFERENCES merchants(id),
                                 CONSTRAINT chk_ledger_acct_type CHECK (type IN ('CUSTOMER_FUNDS','MERCHANT_PAYABLE','PLATFORM_FEE','GST_PAYABLE','REFUND_CLEARING','BANK_SETTLEMENT'))
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- ---------- settlements (created before journal_entries so FK can point to it) ----------
CREATE TABLE settlements (
                             id             BIGINT AUTO_INCREMENT PRIMARY KEY,
                             public_id      VARCHAR(40)  NOT NULL,                    -- setl_xxxxxxxx
                             merchant_id    BIGINT       NOT NULL,
                             period_start   DATETIME(6)  NOT NULL,
                             period_end     DATETIME(6)  NOT NULL,
                             gross_amount   BIGINT       NOT NULL,
                             fee_amount     BIGINT       NOT NULL,
                             tax_amount     BIGINT       NOT NULL,
                             refund_amount  BIGINT       NOT NULL DEFAULT 0,
                             net_amount     BIGINT       NOT NULL,                    -- gross - fee - tax - refunds
                             payment_count  INT          NOT NULL,
                             status         VARCHAR(20)  NOT NULL DEFAULT 'PENDING',
                             utr            VARCHAR(40),                              -- simulated bank transfer ref
                             created_at     DATETIME(6)  NOT NULL DEFAULT CURRENT_TIMESTAMP(6),
                             processed_at   DATETIME(6),
                             CONSTRAINT uq_settlements_public_id UNIQUE (public_id),
                             CONSTRAINT uq_settlement_period UNIQUE (merchant_id, period_start, period_end),
                             CONSTRAINT fk_settlements_merchant FOREIGN KEY (merchant_id) REFERENCES merchants(id),
                             CONSTRAINT chk_settlement_status CHECK (status IN ('PENDING','PROCESSED','FAILED')),
                             CONSTRAINT chk_settlement_net CHECK (net_amount = gross_amount - fee_amount - tax_amount - refund_amount)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- One journal entry = one business event (e.g. a capture). Contains >= 2 lines.
CREATE TABLE journal_entries (
                                 id             BIGINT AUTO_INCREMENT PRIMARY KEY,
                                 payment_id     BIGINT,
                                 refund_id      BIGINT,
                                 settlement_id  BIGINT,
                                 description    VARCHAR(255) NOT NULL,
                                 created_at     DATETIME(6)  NOT NULL DEFAULT CURRENT_TIMESTAMP(6),
                                 CONSTRAINT fk_journal_payment    FOREIGN KEY (payment_id)    REFERENCES payments(id),
                                 CONSTRAINT fk_journal_refund     FOREIGN KEY (refund_id)     REFERENCES refunds(id),
                                 CONSTRAINT fk_journal_settlement FOREIGN KEY (settlement_id) REFERENCES settlements(id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;
CREATE INDEX idx_journal_payment ON journal_entries(payment_id);

CREATE TABLE ledger_lines (
                              id          BIGINT AUTO_INCREMENT PRIMARY KEY,
                              journal_id  BIGINT       NOT NULL,
                              account_id  BIGINT       NOT NULL,
                              direction   VARCHAR(10)  NOT NULL,
                              amount      BIGINT       NOT NULL,
                              created_at  DATETIME(6)  NOT NULL DEFAULT CURRENT_TIMESTAMP(6),
                              CONSTRAINT fk_lines_journal FOREIGN KEY (journal_id) REFERENCES journal_entries(id),
                              CONSTRAINT fk_lines_account FOREIGN KEY (account_id) REFERENCES ledger_accounts(id),
                              CONSTRAINT chk_line_direction CHECK (direction IN ('DEBIT','CREDIT')),
                              CONSTRAINT chk_line_amount CHECK (amount > 0)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;
CREATE INDEX idx_lines_journal ON ledger_lines(journal_id);
CREATE INDEX idx_lines_account ON ledger_lines(account_id);

-- Ledger is append-only: block updates and deletes.
-- NOTE: MySQL has no deferred constraint triggers, so "debits = credits" is
-- enforced in the service layer (one @Transactional method that builds all
-- lines and checks the sum before saving). See the verification query in README.
DELIMITER $$

CREATE TRIGGER trg_lines_no_update BEFORE UPDATE ON ledger_lines
    FOR EACH ROW BEGIN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Ledger is append-only';
END$$

    CREATE TRIGGER trg_lines_no_delete BEFORE DELETE ON ledger_lines
        FOR EACH ROW BEGIN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Ledger is append-only';
END$$

        CREATE TRIGGER trg_journal_no_update BEFORE UPDATE ON journal_entries
            FOR EACH ROW BEGIN
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Ledger is append-only';
END$$

            CREATE TRIGGER trg_journal_no_delete BEFORE DELETE ON journal_entries
                FOR EACH ROW BEGIN
                SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Ledger is append-only';
END$$

                DELIMITER ;

-- Verification query: should always return zero rows.
-- SELECT journal_id,
--        SUM(CASE WHEN direction='DEBIT' THEN amount ELSE -amount END) AS diff
--   FROM ledger_lines GROUP BY journal_id HAVING diff <> 0;

-- Links payments to the settlement that paid them out (a payment settles once)
                CREATE TABLE settlement_items (
                                                  settlement_id  BIGINT NOT NULL,
                                                  payment_id     BIGINT NOT NULL,
                                                  PRIMARY KEY (settlement_id, payment_id),
                                                  CONSTRAINT uq_settlement_item_payment UNIQUE (payment_id),
                                                  CONSTRAINT fk_items_settlement FOREIGN KEY (settlement_id) REFERENCES settlements(id) ON DELETE CASCADE,
                                                  CONSTRAINT fk_items_payment    FOREIGN KEY (payment_id)    REFERENCES payments(id)
                ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- ---------- webhooks ----------
                CREATE TABLE webhook_endpoints (
                                                   id              BIGINT AUTO_INCREMENT PRIMARY KEY,
                                                   merchant_id     BIGINT       NOT NULL,
                                                   url             VARCHAR(500) NOT NULL,
                                                   signing_secret  VARCHAR(100) NOT NULL,                   -- used for HMAC-SHA256 signature
                                                   events          JSON         NOT NULL,                   -- e.g. ["payment.captured","payment.failed"]
                                                   active          BOOLEAN      NOT NULL DEFAULT TRUE,
                                                   created_at      DATETIME(6)  NOT NULL DEFAULT CURRENT_TIMESTAMP(6),
                                                   CONSTRAINT fk_webhook_endpoint_merchant FOREIGN KEY (merchant_id) REFERENCES merchants(id) ON DELETE CASCADE
                ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;
                CREATE INDEX idx_webhook_endpoints_merchant ON webhook_endpoints(merchant_id);

                CREATE TABLE webhook_deliveries (
                                                    id                BIGINT AUTO_INCREMENT PRIMARY KEY,
                                                    endpoint_id       BIGINT       NOT NULL,
                                                    event_id          VARCHAR(40)  NOT NULL,                 -- evt_xxxx, same across retries
                                                    event_type        VARCHAR(50)  NOT NULL,
                                                    payload           JSON         NOT NULL,
                                                    status            VARCHAR(20)  NOT NULL DEFAULT 'PENDING',
                                                    attempt_count     INT          NOT NULL DEFAULT 0,
                                                    next_attempt_at   DATETIME(6)  NOT NULL DEFAULT CURRENT_TIMESTAMP(6),
                                                    last_http_status  INT,
                                                    last_error        VARCHAR(500),
                                                    created_at        DATETIME(6)  NOT NULL DEFAULT CURRENT_TIMESTAMP(6),
                                                    delivered_at      DATETIME(6),
                                                    CONSTRAINT fk_delivery_endpoint FOREIGN KEY (endpoint_id) REFERENCES webhook_endpoints(id) ON DELETE CASCADE,
                                                    CONSTRAINT chk_delivery_status CHECK (status IN ('PENDING','SUCCESS','FAILED','DEAD'))
                ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;
-- Retry worker polls: WHERE status IN ('PENDING','FAILED') AND next_attempt_at <= NOW()
                CREATE INDEX idx_deliveries_due ON webhook_deliveries(status, next_attempt_at);
                CREATE INDEX idx_deliveries_endpoint ON webhook_deliveries(endpoint_id, created_at);

-- ---------- audit_logs ----------
                CREATE TABLE audit_logs (
                                            id           BIGINT AUTO_INCREMENT PRIMARY KEY,
                                            merchant_id  BIGINT,
                                            actor        VARCHAR(100) NOT NULL,                      -- email or key_id
                                            action       VARCHAR(60)  NOT NULL,                      -- e.g. PAYMENT_CAPTURED, KEY_REVOKED
                                            entity_type  VARCHAR(40),
                                            entity_id    VARCHAR(60),
                                            ip_address   VARCHAR(45),
                                            details      JSON,
                                            created_at   DATETIME(6)  NOT NULL DEFAULT CURRENT_TIMESTAMP(6),
                                            CONSTRAINT fk_audit_merchant FOREIGN KEY (merchant_id) REFERENCES merchants(id)
                ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;
                CREATE INDEX idx_audit_merchant_created ON audit_logs(merchant_id, created_at);
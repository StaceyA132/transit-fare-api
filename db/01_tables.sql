-- Core tables for the ticket sales and fare system.

CREATE TABLE rider_types (
    code          VARCHAR2(20)  PRIMARY KEY,
    label         VARCHAR2(60)  NOT NULL,
    discount_pct  NUMBER(5,2)   DEFAULT 0 NOT NULL
                  CONSTRAINT ck_rider_discount CHECK (discount_pct BETWEEN 0 AND 100)
);

CREATE TABLE fare_products (
    product_id    NUMBER GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    code          VARCHAR2(30)  NOT NULL CONSTRAINT uq_product_code UNIQUE,
    name          VARCHAR2(100) NOT NULL,
    product_type  VARCHAR2(20)  NOT NULL
                  CONSTRAINT ck_product_type CHECK (product_type IN ('SINGLE', 'PASS', 'CARD_RELOAD')),
    base_price    NUMBER(8,2)
                  CONSTRAINT ck_product_price CHECK (base_price IS NULL OR base_price >= 0),
    valid_days    NUMBER(3),
    active        CHAR(1) DEFAULT 'Y' NOT NULL CONSTRAINT ck_product_active CHECK (active IN ('Y', 'N'))
);

CREATE TABLE stations (
    station_id    NUMBER GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    name          VARCHAR2(100) NOT NULL,
    borough       VARCHAR2(40)  NOT NULL
);

CREATE TABLE ticket_machines (
    machine_id    VARCHAR2(20)  PRIMARY KEY,
    station_id    NUMBER        NOT NULL CONSTRAINT fk_machine_station REFERENCES stations (station_id),
    status        VARCHAR2(20)  DEFAULT 'ACTIVE' NOT NULL
                  CONSTRAINT ck_machine_status CHECK (status IN ('ACTIVE', 'OUT_OF_SERVICE'))
);

CREATE TABLE fare_cards (
    card_id       NUMBER GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    card_number   VARCHAR2(16)  NOT NULL CONSTRAINT uq_card_number UNIQUE,
    rider_type    VARCHAR2(20)  NOT NULL CONSTRAINT fk_card_rider REFERENCES rider_types (code),
    balance       NUMBER(8,2)   DEFAULT 0 NOT NULL CONSTRAINT ck_card_balance CHECK (balance >= 0),
    status        VARCHAR2(20)  DEFAULT 'ACTIVE' NOT NULL
                  CONSTRAINT ck_card_status CHECK (status IN ('ACTIVE', 'BLOCKED')),
    issued_at     TIMESTAMP     DEFAULT SYSTIMESTAMP NOT NULL
);

CREATE TABLE sales (
    sale_id         NUMBER GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    machine_id      VARCHAR2(20)  NOT NULL CONSTRAINT fk_sale_machine REFERENCES ticket_machines (machine_id),
    product_id      NUMBER        NOT NULL CONSTRAINT fk_sale_product REFERENCES fare_products (product_id),
    rider_type      VARCHAR2(20)  NOT NULL CONSTRAINT fk_sale_rider REFERENCES rider_types (code),
    quantity        NUMBER(3)     NOT NULL CONSTRAINT ck_sale_qty CHECK (quantity BETWEEN 1 AND 10),
    unit_price      NUMBER(8,2)   NOT NULL,
    total_amount    NUMBER(8,2)   NOT NULL,
    payment_method  VARCHAR2(20)  NOT NULL
                    CONSTRAINT ck_sale_payment CHECK (payment_method IN ('CASH', 'CREDIT', 'DEBIT', 'FARE_CARD')),
    card_id         NUMBER        CONSTRAINT fk_sale_card REFERENCES fare_cards (card_id),
    status          VARCHAR2(20)  DEFAULT 'COMPLETED' NOT NULL
                    CONSTRAINT ck_sale_status CHECK (status IN ('COMPLETED', 'REFUNDED')),
    sold_at         TIMESTAMP     DEFAULT SYSTIMESTAMP NOT NULL
);

CREATE INDEX ix_sales_sold_at ON sales (sold_at);
CREATE INDEX ix_sales_machine ON sales (machine_id);

-- Filled by trg_sales_audit: one row per new sale and per status change.
CREATE TABLE sale_audit (
    audit_id      NUMBER GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    sale_id       NUMBER        NOT NULL,
    action        VARCHAR2(20)  NOT NULL,
    old_status    VARCHAR2(20),
    new_status    VARCHAR2(20),
    amount        NUMBER(8,2),
    changed_by    VARCHAR2(128) DEFAULT SYS_CONTEXT('USERENV', 'SESSION_USER') NOT NULL,
    changed_at    TIMESTAMP     DEFAULT SYSTIMESTAMP NOT NULL
);

-- Filled by trg_fare_price_history whenever a fare changes.
CREATE TABLE fare_price_history (
    history_id    NUMBER GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    product_id    NUMBER        NOT NULL,
    old_price     NUMBER(8,2),
    new_price     NUMBER(8,2),
    changed_at    TIMESTAMP     DEFAULT SYSTIMESTAMP NOT NULL
);

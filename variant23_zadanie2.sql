-- =============================================================================
-- ОПБД. Вариант 23 — Курьерская служба. Задание 2: продакшн-схема (>= 10 таблиц)
-- =============================================================================
-- Автор: Юрин Глеб Дмитриевич
-- Группа: РПО 25/5
-- СУБД: PostgreSQL 15+ (проект проверен на PostgreSQL 17.4, см. README.md)
--
-- ТРЕБОВАНИЕ ЗАКАЗЧИКА (п. 2 задания):
--   «Клиенты-отправители, получатели, адреса/города, отправления,
--    тарифы по весу/расстоянию, курьеры, маршруты, статусы отправления,
--    история статусов, оплаты, филиалы, штрафы, возвраты».
--
-- РЕАЛИЗАЦИЯ — 14 таблиц:
--    1. cities                  — города
--    2. branches                — филиалы
--    3. addresses               — адреса (город + улица/дом/квартира)
--    4. sender_clients          — клиенты-отправители
--    5. recipients              — получатели
--    6. couriers                — курьеры
--    7. routes                  — маршруты (пара городов + расстояние)
--    8. tariffs                 — тарифы по паре городов и весу
--    9. shipment_statuses       — справочник статусов отправления
--   10. shipments               — отправления
--   11. shipment_status_history — история/журнал статусов (пишет триггер, зад. 3)
--   12. payments                — оплаты отправлений
--   13. fines                   — штрафы (в т.ч. курьерам)
--   14. returns                 — возвраты отправлений
--
-- Отличия от zadanie1.sql: статус — ссылка на справочник (FK), а не TEXT;
-- маршрут и тариф разнесены (BCNF, см. docs/01_normalization.md);
-- добавлены история статусов, оплаты, штрафы, возвраты, маршруты.
--
-- ПОРЯДОК ЗАПУСКА: psql -d variant23_courier -v ON_ERROR_STOP=1 -f variant23_zadanie2.sql
-- Файл самодостаточен: в начале удаляет объекты этого варианта (включая
-- представления заданий 3–4, если они уже были созданы), поэтому его можно
-- запускать поверх zadanie1.sql и повторно.
-- =============================================================================

BEGIN;

-- Снимаем зависимости представлений/функций заданий 3–4 (если были созданы).
DROP VIEW IF EXISTS v_public_tracking CASCADE;
DROP MATERIALIZED VIEW IF EXISTS mv_avg_delivery_by_cities CASCADE;
DROP VIEW IF EXISTS v_status_history_audit CASCADE;
DROP VIEW IF EXISTS v_courier_shipments CASCADE;
DROP VIEW IF EXISTS v_shipments_masked_for_analytics CASCADE;
DROP VIEW IF EXISTS v_report_courier_stats CASCADE;
DROP VIEW IF EXISTS v_report_status_counts CASCADE;
DROP VIEW IF EXISTS v_report_avg_delivery_by_cities CASCADE;
DROP FUNCTION IF EXISTS fn_get_tracking_info(TEXT) CASCADE;
DROP FUNCTION IF EXISTS fn_mask_phone(TEXT) CASCADE;
DROP PROCEDURE IF EXISTS sp_change_shipment_status(BIGINT, TEXT, BIGINT, TEXT) CASCADE;

DROP TABLE IF EXISTS returns CASCADE;
DROP TABLE IF EXISTS fines CASCADE;
DROP TABLE IF EXISTS payments CASCADE;
DROP TABLE IF EXISTS shipment_status_history CASCADE;
DROP TABLE IF EXISTS shipments CASCADE;
DROP TABLE IF EXISTS shipment_statuses CASCADE;
DROP TABLE IF EXISTS tariffs CASCADE;
DROP TABLE IF EXISTS routes CASCADE;
DROP TABLE IF EXISTS couriers CASCADE;
DROP TABLE IF EXISTS recipients CASCADE;
DROP TABLE IF EXISTS sender_clients CASCADE;
DROP TABLE IF EXISTS addresses CASCADE;
DROP TABLE IF EXISTS branches CASCADE;
DROP TABLE IF EXISTS cities CASCADE;

-- 1. Города ---------------------------------------------------------------------
CREATE TABLE cities (
    city_id   BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    city_name TEXT        NOT NULL UNIQUE,
    region    TEXT,
    country   TEXT        NOT NULL DEFAULT 'Россия'
);
COMMENT ON TABLE cities IS 'Города отправления/назначения и филиалов.';

-- 2. Филиалы --------------------------------------------------------------------
CREATE TABLE branches (
    branch_id   BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    branch_name TEXT NOT NULL UNIQUE,
    city_id     BIGINT NOT NULL REFERENCES cities (city_id) ON DELETE RESTRICT,
    address     TEXT NOT NULL,
    phone       TEXT,
    opened_on   DATE
);
COMMENT ON TABLE branches IS 'Филиалы (отделения) курьерской службы.';

-- 3. Адреса ---------------------------------------------------------------------
CREATE TABLE addresses (
    address_id  BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    city_id     BIGINT NOT NULL REFERENCES cities (city_id) ON DELETE RESTRICT,
    street      TEXT   NOT NULL,
    house       TEXT   NOT NULL,
    apartment   TEXT,
    postal_code TEXT   CHECK (postal_code IS NULL OR postal_code ~ '^\d{6}$'),
    full_address TEXT GENERATED ALWAYS AS (
        street || ', д. ' || house || COALESCE(', кв. ' || apartment, '')
    ) STORED
);
COMMENT ON TABLE addresses IS 'Адреса отправителя и получателя; город — ссылка, а не текстом.';

-- 4. Клиенты-отправители ----------------------------------------------------------
CREATE TABLE sender_clients (
    client_id        BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    full_name        TEXT NOT NULL,
    phone            TEXT NOT NULL UNIQUE,
    email            TEXT UNIQUE,
    passport_series  TEXT CHECK (passport_series IS NULL OR passport_series ~ '^\d{4}$'),
    passport_number  TEXT CHECK (passport_number IS NULL OR passport_number ~ '^\d{6}$'),
    discount_percent NUMERIC(5, 2) NOT NULL DEFAULT 0
        CHECK (discount_percent BETWEEN 0 AND 90),
    created_at       TIMESTAMPTZ NOT NULL DEFAULT now(),
    CONSTRAINT chk_sender_passport_pair
        CHECK ((passport_series IS NULL) = (passport_number IS NULL)),
    CONSTRAINT uq_sender_passport UNIQUE (passport_series, passport_number)
);
COMMENT ON TABLE sender_clients IS 'Зарегистрированные клиенты-отправители. Паспорт — только здесь.';
COMMENT ON COLUMN sender_clients.phone IS 'Основной телефон клиента (UNIQUE по допущению docs/02).';

-- 5. Получатели -------------------------------------------------------------------
CREATE TABLE recipients (
    recipient_id    BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    full_name       TEXT NOT NULL,
    phone           TEXT NOT NULL,
    email           TEXT,
    default_city_id BIGINT REFERENCES cities (city_id) ON DELETE SET NULL,
    notes           TEXT
);
COMMENT ON TABLE recipients IS 'Получатели отправлений (могут не быть клиентами компании).';

-- 6. Курьеры ----------------------------------------------------------------------
CREATE TABLE couriers (
    courier_id   BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    full_name    TEXT NOT NULL,
    phone        TEXT NOT NULL UNIQUE,
    email        TEXT UNIQUE,
    branch_id    BIGINT NOT NULL REFERENCES branches (branch_id) ON DELETE RESTRICT,
    vehicle_type TEXT NOT NULL DEFAULT 'foot'
        CHECK (vehicle_type IN ('foot', 'bike', 'car', 'motorcycle')),
    is_active    BOOLEAN NOT NULL DEFAULT TRUE,
    hired_at     DATE
);
COMMENT ON TABLE couriers IS 'Курьеры, закреплённые за филиалом. Паспорт курьера в схеме отсутствует (минимизация ПДн).';

-- 7. Маршруты ---------------------------------------------------------------------
-- Отдельная таблица именно ради BCNF: расстояние зависит только от пары
-- городов (from_city_id, to_city_id) -> distance_km, а цена — ещё и от веса.
-- Если хранить расстояние и тарифы в одной таблице, определитель
-- (from, to) не будет ключом и расстояние продублируется в каждой
-- весовой категории.
CREATE TABLE routes (
    route_id        BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    from_city_id    BIGINT NOT NULL REFERENCES cities (city_id) ON DELETE RESTRICT,
    to_city_id      BIGINT NOT NULL REFERENCES cities (city_id) ON DELETE RESTRICT,
    distance_km     NUMERIC(10, 2) NOT NULL CHECK (distance_km > 0),
    estimated_hours NUMERIC(6, 2)  NOT NULL CHECK (estimated_hours > 0),
    is_active       BOOLEAN NOT NULL DEFAULT TRUE,
    CONSTRAINT chk_routes_cities CHECK (from_city_id <> to_city_id),
    CONSTRAINT uq_routes_from_to UNIQUE (from_city_id, to_city_id)
);
COMMENT ON TABLE routes IS 'Маршруты между городами: расстояние и нормативное время в пути.';

-- 8. Тарифы (по весу и паре городов; расстояние берётся из routes) ----------------
CREATE TABLE tariffs (
    tariff_id         BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    tariff_name       TEXT NOT NULL UNIQUE,
    from_city_id      BIGINT NOT NULL REFERENCES cities (city_id) ON DELETE RESTRICT,
    to_city_id        BIGINT NOT NULL REFERENCES cities (city_id) ON DELETE RESTRICT,
    min_weight_kg     NUMERIC(10, 3) NOT NULL CHECK (min_weight_kg >= 0),
    max_weight_kg     NUMERIC(10, 3) NOT NULL,
    base_price_rub    NUMERIC(12, 2) NOT NULL CHECK (base_price_rub >= 0),
    price_per_kg_rub  NUMERIC(12, 2) NOT NULL CHECK (price_per_kg_rub >= 0),
    currency          CHAR(3) NOT NULL DEFAULT 'RUB',
    is_active         BOOLEAN NOT NULL DEFAULT TRUE,
    CONSTRAINT chk_tariffs_weight_range CHECK (max_weight_kg > min_weight_kg),
    CONSTRAINT chk_tariffs_cities CHECK (from_city_id <> to_city_id),
    CONSTRAINT uq_tariffs_route_weight
        UNIQUE (from_city_id, to_city_id, min_weight_kg, max_weight_kg)
);
COMMENT ON TABLE tariffs IS 'Тарифы: пара городов + весовая категория. Цена = base + price_per_kg * weight.';

-- 9. Справочник статусов отправления ----------------------------------------------
CREATE TABLE shipment_statuses (
    status_id   SMALLINT PRIMARY KEY,
    status_code TEXT    NOT NULL UNIQUE,
    status_name TEXT    NOT NULL UNIQUE,
    is_final    BOOLEAN NOT NULL DEFAULT FALSE
);
COMMENT ON TABLE shipment_statuses IS 'Справочник статусов. is_final=TRUE: DELIVERED, RETURNED, CANCELLED — менять дальше нельзя (триггер).';

INSERT INTO shipment_statuses (status_id, status_code, status_name, is_final) VALUES
    (1, 'CREATED',             'Создано',                          FALSE),
    (2, 'ACCEPTED_AT_BRANCH',  'Принято в филиале',                FALSE),
    (3, 'IN_TRANSIT',          'В пути',                           FALSE),
    (4, 'OUT_FOR_DELIVERY',    'Курьер выехал к получателю',       FALSE),
    (5, 'DELIVERED',           'Доставлено',                       TRUE),
    (6, 'DELAYED',             'Задержано',                        FALSE),
    (7, 'RETURNED',            'Возвращено',                       TRUE),
    (8, 'CANCELLED',           'Отменено',                         TRUE)
ON CONFLICT (status_id) DO NOTHING;

-- 10. Отправления ------------------------------------------------------------------
CREATE TABLE shipments (
    shipment_id          BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    tracking_number      TEXT NOT NULL UNIQUE
        CHECK (tracking_number ~ '^[A-Za-z0-9][A-Za-z0-9-]{5,31}$'),
    sender_client_id     BIGINT NOT NULL REFERENCES sender_clients (client_id) ON DELETE RESTRICT,
    recipient_id         BIGINT NOT NULL REFERENCES recipients (recipient_id) ON DELETE RESTRICT,
    sender_address_id    BIGINT REFERENCES addresses (address_id) ON DELETE RESTRICT,
    recipient_address_id BIGINT NOT NULL REFERENCES addresses (address_id) ON DELETE RESTRICT,
    branch_from_id       BIGINT NOT NULL REFERENCES branches (branch_id) ON DELETE RESTRICT,
    branch_to_id         BIGINT REFERENCES branches (branch_id) ON DELETE SET NULL,
    courier_id           BIGINT REFERENCES couriers (courier_id) ON DELETE SET NULL,
    route_id             BIGINT REFERENCES routes (route_id) ON DELETE SET NULL,
    tariff_id            BIGINT REFERENCES tariffs (tariff_id) ON DELETE SET NULL,
    current_status_id    SMALLINT NOT NULL
        REFERENCES shipment_statuses (status_id) ON DELETE RESTRICT,
    weight_kg            NUMERIC(10, 3) NOT NULL CHECK (weight_kg > 0),
    declared_value_rub   NUMERIC(12, 2) NOT NULL DEFAULT 0 CHECK (declared_value_rub >= 0),
    price_rub            NUMERIC(12, 2) NOT NULL CHECK (price_rub >= 0),
    payment_method       TEXT NOT NULL DEFAULT 'card'
        CHECK (payment_method IN ('cash', 'card', 'online', 'account')),
    created_at           TIMESTAMPTZ NOT NULL DEFAULT now(),
    accepted_at          TIMESTAMPTZ,
    delivered_at         TIMESTAMPTZ,
    returned_at          TIMESTAMPTZ,
    promised_by_at       TIMESTAMPTZ,
    client_notes         TEXT,
    CONSTRAINT chk_shipments_branch_from_to CHECK (branch_from_id <> branch_to_id),
    CONSTRAINT chk_shipments_delivered_after_created
        CHECK (delivered_at IS NULL OR delivered_at >= created_at),
    CONSTRAINT chk_shipments_returned_after_created
        CHECK (returned_at IS NULL OR returned_at >= created_at),
    CONSTRAINT chk_shipments_accepted_after_created
        CHECK (accepted_at IS NULL OR accepted_at >= created_at)
);
COMMENT ON TABLE shipments IS 'Отправления. Хранит только ссылки на справочники и согласованную цену.';
COMMENT ON COLUMN shipments.tracking_number IS 'Уникальный публичный трек-номер (по нему — трекинг в задании 4).';
COMMENT ON COLUMN shipments.price_rub IS 'Итоговая согласованная цена отправления, руб. Курьер её не видит (зад. 3).';
COMMENT ON COLUMN shipments.current_status_id IS 'Текущий статус (справочник). Полная история — в shipment_status_history.';

-- 11. История статусов (журнал аудита; заполняет триггер из задания 3) -------------
CREATE TABLE shipment_status_history (
    history_id         BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    shipment_id        BIGINT NOT NULL REFERENCES shipments (shipment_id) ON DELETE CASCADE,
    status_id          SMALLINT NOT NULL REFERENCES shipment_statuses (status_id) ON DELETE RESTRICT,
    changed_by_courier_id BIGINT REFERENCES couriers (courier_id) ON DELETE SET NULL,
    branch_id          BIGINT REFERENCES branches (branch_id) ON DELETE SET NULL,
    location_city_id   BIGINT REFERENCES cities (city_id) ON DELETE SET NULL,
    comment            TEXT,
    changed_at         TIMESTAMPTZ NOT NULL DEFAULT now()
);
COMMENT ON TABLE shipment_status_history IS 'Журнал аудита: каждое создание/смена статуса отправления (пишет триггер trg_shipments_status_audit).';

-- 12. Оплаты ----------------------------------------------------------------------
CREATE TABLE payments (
    payment_id          BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    shipment_id         BIGINT NOT NULL REFERENCES shipments (shipment_id) ON DELETE CASCADE,
    payer_client_id     BIGINT REFERENCES sender_clients (client_id) ON DELETE SET NULL,
    amount_rub          NUMERIC(12, 2) NOT NULL CHECK (amount_rub > 0),
    payment_method      TEXT NOT NULL DEFAULT 'card'
        CHECK (payment_method IN ('cash', 'card', 'online', 'account')),
    payment_status      TEXT NOT NULL DEFAULT 'pending'
        CHECK (payment_status IN ('pending', 'paid', 'refunded', 'failed', 'cancelled')),
    external_receipt_no TEXT UNIQUE,
    paid_at             TIMESTAMPTZ,
    created_at          TIMESTAMPTZ NOT NULL DEFAULT now(),
    CONSTRAINT chk_payments_paid_at CHECK (payment_status <> 'paid' OR paid_at IS NOT NULL)
);
COMMENT ON TABLE payments IS 'Платежи по отправлениям. Допустимы несколько платежей (предоплата/доплата) — см. допущения.';

-- 13. Штрафы ----------------------------------------------------------------------
CREATE TABLE fines (
    fine_id      BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    courier_id   BIGINT REFERENCES couriers (courier_id) ON DELETE SET NULL,
    shipment_id  BIGINT REFERENCES shipments (shipment_id) ON DELETE SET NULL,
    fine_reason  TEXT NOT NULL,
    amount_rub   NUMERIC(12, 2) NOT NULL CHECK (amount_rub > 0),
    issued_at    TIMESTAMPTZ NOT NULL DEFAULT now(),
    paid_at      TIMESTAMPTZ,
    CONSTRAINT chk_fines_paid_after_issued
        CHECK (paid_at IS NULL OR paid_at >= issued_at)
);
COMMENT ON TABLE fines IS 'Штрафы: чаще всего курьеру за срыв срока; могут быть не привязаны к отправлению.';

-- 14. Возвраты --------------------------------------------------------------------
CREATE TABLE returns (
    return_id       BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    shipment_id     BIGINT NOT NULL UNIQUE REFERENCES shipments (shipment_id) ON DELETE CASCADE,
    return_reason   TEXT NOT NULL,
    return_cost_rub NUMERIC(12, 2) NOT NULL DEFAULT 0 CHECK (return_cost_rub >= 0),
    return_status   TEXT NOT NULL DEFAULT 'initiated'
        CHECK (return_status IN ('initiated', 'in_transit_back', 'completed', 'rejected')),
    initiated_at    TIMESTAMPTZ NOT NULL DEFAULT now(),
    completed_at    TIMESTAMPTZ,
    CONSTRAINT chk_returns_completed_after_initiated
        CHECK (completed_at IS NULL OR completed_at >= initiated_at)
);
COMMENT ON TABLE returns IS 'Возвраты отправлений: не более одного на отправление (UNIQUE shipment_id).';

-- Индексы по внешним ключам и типовым выборкам -------------------------------------
CREATE INDEX idx_branches_city_id        ON branches (city_id);
CREATE INDEX idx_addresses_city_id       ON addresses (city_id);
CREATE INDEX idx_recipients_default_city ON recipients (default_city_id);
CREATE INDEX idx_couriers_branch_id      ON couriers (branch_id);
CREATE INDEX idx_routes_from_id          ON routes (from_city_id);
CREATE INDEX idx_routes_to_id            ON routes (to_city_id);
CREATE INDEX idx_tariffs_from_to         ON tariffs (from_city_id, to_city_id);
CREATE INDEX idx_shipments_sender_id     ON shipments (sender_client_id);
CREATE INDEX idx_shipments_recipient_id  ON shipments (recipient_id);
CREATE INDEX idx_shipments_courier_id    ON shipments (courier_id);
CREATE INDEX idx_shipments_branch_from   ON shipments (branch_from_id);
CREATE INDEX idx_shipments_route_id      ON shipments (route_id);
CREATE INDEX idx_shipments_status_created ON shipments (current_status_id, created_at DESC);
CREATE INDEX idx_shipments_created_at    ON shipments (created_at DESC);
CREATE INDEX idx_history_shipment_changed ON shipment_status_history (shipment_id, changed_at DESC);
CREATE INDEX idx_history_courier_changed  ON shipment_status_history (changed_by_courier_id, changed_at DESC);
CREATE INDEX idx_payments_shipment_id    ON payments (shipment_id);
CREATE INDEX idx_payments_status         ON payments (payment_status, created_at DESC);
CREATE INDEX idx_fines_courier_id        ON fines (courier_id);
CREATE INDEX idx_fines_shipment_id       ON fines (shipment_id);

COMMIT;

-- =============================================================================
-- Проверка: должно вывести 14 таблиц.
--   SELECT tablename FROM pg_tables WHERE schemaname='public' ORDER BY 1;
-- =============================================================================

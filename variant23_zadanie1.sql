-- =============================================================================
-- ОПБД. Вариант 23 — Курьерская служба. Задание 1: нормализация плоской таблицы
-- =============================================================================
-- Автор: Юрин Глеб Дмитриевич
-- Группа: РПО 25/5
-- СУБД: PostgreSQL 15+ (проект проверен на PostgreSQL 17.4, см. README.md)
--
-- НАЗНАЧЕНИЕ ФАЙЛА
--   Показать переход от исходной «плоской» Excel-таблицы заказчика к схеме
--   в 3НФ/BCNF: что было не так, какие функциональные зависимости (ФЗ)
--   нарушались и какая таблица появилась на каждом шаге.
--   Полный разбор — в docs/01_normalization.md. Здесь — исполняемая схема
--   нормализованного ядра (8 таблиц) с комментариями по каждой таблице.
--
-- ВАЖНО: это самостоятельный демонстрационный вариант ядра схемы.
--   Продакшн-схема из >=10 таблиц — в variant23_zadanie2.sql (она расширенная:
--   там статус хранится ссылкой на справочник, а не текстом, и добавлены
--   маршруты, история статусов, оплаты, штрафы и возвраты).
--   Файл zadanie2.sql при повторном запуске пересоздаёт таблицы, поэтому
--   порядок «zadanie1 -> zadanie2» тоже отрабатывает без ошибок.
--
-- ПОРЯДОК ЗАПУСКА (см. README.md):
--   createdb variant23_courier
--   psql -d variant23_courier -v ON_ERROR_STOP=1 -f variant23_zadanie1.sql
-- =============================================================================

BEGIN;

-- -----------------------------------------------------------------------------
-- 0. ИСХОДНАЯ ПЛОСКАЯ ТАБЛИЦА (НЕ ВЫПОЛНЯЕТСЯ — приведена для наглядности)
-- -----------------------------------------------------------------------------
-- В Excel у заказчика одна строка на отправление, а история статусов и
-- телефоны дописывались в одну ячейку:
--
--   CREATE TABLE flat_shipments_excel (
--       tracking_number      TEXT,  -- Отправление
--       sender_name          TEXT,  -- Отправитель
--       sender_phone         TEXT,  -- Телефон отправителя
--       recipient_name       TEXT,  -- Получатель
--       recipient_phone      TEXT,  -- Телефон получателя
--       city_from            TEXT,  -- Откуда (город)
--       address_from         TEXT,  -- Откуда (адрес)
--       city_to              TEXT,  -- Куда (город)
--       address_to           TEXT,  -- Куда (адрес)
--       weight_kg            NUMERIC,
--       declared_value_rub   NUMERIC,
--       price_rub            NUMERIC, -- Цена
--       courier_name         TEXT,  -- Курьер
--       courier_phone        TEXT,
--       courier_branch       TEXT,
--       created_at           TIMESTAMPTZ, -- Дата создания
--       delivered_at         TIMESTAMPTZ, -- Дата доставки
--       current_status       TEXT,
--       status_history       TEXT   -- «Создано; В пути; Доставлено» в одной ячейке!
--   );
--
-- Примеры аномалий (подробно — docs/01_normalization.md):
--   * телефон и паспорт отправителя повторяются в каждой его строке;
--   * телефон курьера и его филиал повторяются в каждой строке курьера;
--   * цена зависит не только от номера отправления, но и от пары
--     (город_from, город_to, весовой категории) — это тариф, а не атрибут отправления;
--   * история статусов — повторяющаяся группа в одной ячейке (нарушение 1НФ);
--   * параллельная запись «журнала событий» по ключу (номер, дата_смены)
--     даст частичные зависимости отправителя только от части ключа (нарушение 2НФ);
--   * номер -> курьер -> телефон курьера, филиал -> город: транзитивные ФЗ (нарушение 3НФ);
--   * (город_from, город_to) -> расстояние и (город_from, город_to, вес) -> цена
--     в одной таблице: определитель первой ФЗ — не ключ (нарушение BCNF).
-- -----------------------------------------------------------------------------

-- Скрипт идемпотентен в пределах задания 1: пересоздаёт свои таблицы.
DROP TABLE IF EXISTS shipments CASCADE;
DROP TABLE IF EXISTS tariffs CASCADE;
DROP TABLE IF EXISTS couriers CASCADE;
DROP TABLE IF EXISTS recipients CASCADE;
DROP TABLE IF EXISTS sender_clients CASCADE;
DROP TABLE IF EXISTS addresses CASCADE;
DROP TABLE IF EXISTS branches CASCADE;
DROP TABLE IF EXISTS cities CASCADE;

-- -----------------------------------------------------------------------------
-- Шаг 3НФ/BCNF: ГОРОДА вынесены в справочник.
--   ФЗ: city_id -> city_name, region, country
--       city_name -> city_id            (city_name UNIQUE — кандидатный ключ)
--   Определители — ключи => BCNF. Название города больше не повторяется
--   в филиалах, адресах и тарифах (устраняется аномалия обновления).
-- -----------------------------------------------------------------------------
CREATE TABLE cities (
    city_id   BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    city_name TEXT        NOT NULL UNIQUE,
    region    TEXT,
    country   TEXT        NOT NULL DEFAULT 'Россия'
);
COMMENT ON TABLE cities IS 'Справочник городов. ФЗ: city_id -> все атрибуты; city_name -> city_id.';

-- -----------------------------------------------------------------------------
-- Шаг 3НФ: ФИЛИАЛЫ вынесены отдельно и ссылаются на город.
--   ФЗ: branch_id -> branch_name, city_id, address, phone
--       branch_name -> branch_id        (UNIQUE — кандидатный ключ)
--   В плоской таблице: номер_отправления -> филиал -> город филиала
--   (транзитивная зависимость через филиал). После декомпозиции город
--   филиала хранится один раз — в branches.city_id.
-- -----------------------------------------------------------------------------
CREATE TABLE branches (
    branch_id   BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    branch_name TEXT NOT NULL UNIQUE,
    city_id     BIGINT NOT NULL REFERENCES cities (city_id) ON DELETE RESTRICT,
    address     TEXT NOT NULL,
    phone       TEXT
);
COMMENT ON TABLE branches IS 'Филиалы курьерской службы. ФЗ: branch_id -> ...; branch_name -> branch_id.';
CREATE INDEX idx_branches_city_id ON branches (city_id);

-- -----------------------------------------------------------------------------
-- Шаг 3НФ: АДРЕСА вынесены отдельно (адрес = город + улица/дом/квартира).
--   ФЗ: address_id -> city_id, street, house, apartment, postal_code
--   Один и тот же адрес отправителя/получателя больше не дублируется
--   построчно; город адреса не зависит от номера отправления.
-- -----------------------------------------------------------------------------
CREATE TABLE addresses (
    address_id  BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    city_id     BIGINT NOT NULL REFERENCES cities (city_id) ON DELETE RESTRICT,
    street      TEXT   NOT NULL,
    house       TEXT   NOT NULL,
    apartment   TEXT,
    postal_code TEXT   CHECK (postal_code IS NULL OR postal_code ~ '^\d{6}$'),
    -- Производный полный адрес: вычисляется БД, не хранится вручную.
    full_address TEXT GENERATED ALWAYS AS (
        street || ', д. ' || house || COALESCE(', кв. ' || apartment, '')
    ) STORED
);
COMMENT ON TABLE addresses IS 'Адреса отправления и получения. Город хранится ссылкой на cities.';
CREATE INDEX idx_addresses_city_id ON addresses (city_id);

-- -----------------------------------------------------------------------------
-- Шаг 3НФ: ОТПРАВИТЕЛИ (клиенты) вынесены из строки отправления.
--   ФЗ плоской таблицы: отправитель -> телефон отправителя
--   (транзитивно через сущность «клиент»). Теперь:
--   ФЗ: client_id -> full_name, phone, email, паспорт, скидка
--       phone -> client_id              (UNIQUE по допущению о телефоне, см. docs/02)
--   Паспортные данные вынесены именно сюда и НЕ попадают в представления
--   для курьера (задание 3) — в плоской таблице они были в каждой строке.
-- -----------------------------------------------------------------------------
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
COMMENT ON TABLE sender_clients IS 'Клиенты-отправители. Паспорт хранится только здесь, не в shipments.';
COMMENT ON COLUMN sender_clients.discount_percent IS 'Индивидуальная скидка клиента, % (0..90 по допущению).';

-- -----------------------------------------------------------------------------
-- Шаг 3НФ: ПОЛУЧАТЕЛИ вынесены отдельно от отправителей.
--   Обоснование: получатель может не быть зарегистрированным клиентом,
--   а один человек может быть и отправителем, и получателем разных
--   отправлений — это разные роли (см. docs/02_assumptions_and_interpretation.md).
--   ФЗ: recipient_id -> full_name, phone, email, default_city_id
-- -----------------------------------------------------------------------------
CREATE TABLE recipients (
    recipient_id    BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    full_name       TEXT NOT NULL,
    phone           TEXT NOT NULL,
    email           TEXT,
    default_city_id BIGINT REFERENCES cities (city_id) ON DELETE SET NULL
);
COMMENT ON TABLE recipients IS 'Получатели: отдельные от клиентов-отправителей (роль, а не обязательно клиент).';

-- -----------------------------------------------------------------------------
-- Шаг 3НФ: КУРЬЕРЫ вынесены отдельно.
--   ФЗ плоской таблицы: номер -> курьер -> телефон курьера, филиал курьера
--   (транзитивные зависимости). Теперь телефон/филиал хранятся один раз:
--   ФЗ: courier_id -> full_name, phone, branch_id, ...
--       phone -> courier_id             (UNIQUE — кандидатный ключ)
--   Паспортные данные курьера в схему сознательно НЕ внесены (минимизация
--   персональных данных, 152-ФЗ) — курьеру они для работы не нужны.
-- -----------------------------------------------------------------------------
CREATE TABLE couriers (
    courier_id   BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    full_name    TEXT NOT NULL,
    phone        TEXT NOT NULL UNIQUE,
    branch_id    BIGINT NOT NULL REFERENCES branches (branch_id) ON DELETE RESTRICT,
    vehicle_type TEXT NOT NULL DEFAULT 'foot'
        CHECK (vehicle_type IN ('foot', 'bike', 'car', 'motorcycle')),
    is_active    BOOLEAN NOT NULL DEFAULT TRUE,
    hired_at     DATE
);
COMMENT ON TABLE couriers IS 'Курьеры. Телефон и филиал хранятся один раз, а не в каждом отправлении.';
CREATE INDEX idx_couriers_branch_id ON couriers (branch_id);

-- -----------------------------------------------------------------------------
-- Шаг 3НФ/BCNF: ТАРИФЫ вынесены отдельно — цена НЕ атрибут отправления,
-- а результат тарифа и веса.
--   ФЗ плоской таблицы: (город_from, город_to, весовая_категория) -> цена
--   Теперь: tariff_id -> from_city_id, to_city_id, min/max_weight, цены.
--           (from_city_id, to_city_id, min_weight_kg, max_weight_kg) -> цены
--           (UNIQUE — кандидатный ключ, определитель является ключом)
--   Формула цены (допущение): price = base_price_rub + price_per_kg_rub * weight_kg.
--   В shipments сохраняется согласованная итоговая цена price_rub, чтобы
--   последующая смена тарифа не переписывала историю задним числом.
-- -----------------------------------------------------------------------------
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
COMMENT ON TABLE tariffs IS 'Тарифы по паре городов и весовой категории. Цена отправления вычисляется из тарифа.';
CREATE INDEX idx_tariffs_from_to ON tariffs (from_city_id, to_city_id);

-- -----------------------------------------------------------------------------
-- ИТОГОВАЯ ТАБЛИЦА ОТПРАВЛЕНИЙ (ядро, 3НФ/BCNF).
--   ФЗ: shipment_id -> все атрибуты отправления
--       tracking_number -> shipment_id  (UNIQUE — второй кандидатный ключ)
--   Оба определителя — суперключи => BCNF по атрибутам отправления.
--   Все неключевые атрибуты зависят от номера отправления целиком
--   (нет частичных зависимостей — 2НФ) и не зависят транзитивно от
--   других сущностей (нет телефонов, названий городов и тарифов — 3НФ):
--   хранятся только ссылки (FK) на справочники выше.
--
--   Ограничение этого учебного варианта ядра: текущий статус — TEXT с CHECK.
--   В продакшн-схеме (zadanie2) статус заменён на FK на shipment_statuses,
--   а история изменений вынесена в отдельную таблицу (1НФ для истории).
-- -----------------------------------------------------------------------------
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
    tariff_id            BIGINT REFERENCES tariffs (tariff_id) ON DELETE SET NULL,
    weight_kg            NUMERIC(10, 3) NOT NULL CHECK (weight_kg > 0),
    declared_value_rub   NUMERIC(12, 2) NOT NULL DEFAULT 0 CHECK (declared_value_rub >= 0),
    price_rub            NUMERIC(12, 2) NOT NULL CHECK (price_rub >= 0),
    payment_method       TEXT NOT NULL DEFAULT 'card'
        CHECK (payment_method IN ('cash', 'card', 'online', 'account')),
    current_status       TEXT NOT NULL DEFAULT 'CREATED'
        CHECK (current_status IN ('CREATED', 'ACCEPTED_AT_BRANCH', 'IN_TRANSIT',
                                  'OUT_FOR_DELIVERY', 'DELIVERED', 'DELAYED',
                                  'RETURNED', 'CANCELLED')),
    created_at           TIMESTAMPTZ NOT NULL DEFAULT now(),
    delivered_at         TIMESTAMPTZ,
    returned_at          TIMESTAMPTZ,
    promised_by_at       TIMESTAMPTZ,
    client_notes         TEXT,
    CONSTRAINT chk_shipments_branch_from_to CHECK (branch_from_id <> branch_to_id),
    CONSTRAINT chk_shipments_delivered_after_created
        CHECK (delivered_at IS NULL OR delivered_at >= created_at),
    CONSTRAINT chk_shipments_returned_after_created
        CHECK (returned_at IS NULL OR returned_at >= created_at)
);
COMMENT ON TABLE shipments IS 'Отправления: только FK на справочники, без телефонов/городов/тарифов текстом (3НФ/BCNF).';
COMMENT ON COLUMN shipments.tracking_number IS 'Публичный трек-номер, уникальный и неизменный (латиница/цифры/дефис).';
COMMENT ON COLUMN shipments.price_rub IS 'Согласованная итоговая цена при оформлении; не пересчитывается при смене тарифа.';

CREATE INDEX idx_shipments_sender_id ON shipments (sender_client_id);
CREATE INDEX idx_shipments_recipient_id ON shipments (recipient_id);
CREATE INDEX idx_shipments_courier_id ON shipments (courier_id);
CREATE INDEX idx_shipments_created_at ON shipments (created_at DESC);
CREATE INDEX idx_shipments_status_created ON shipments (current_status, created_at DESC);

COMMIT;

-- =============================================================================
-- Проверка после запуска (ручные запросы для самоконтроля):
--   \dt
--   SELECT tablename FROM pg_tables WHERE schemaname = 'public' ORDER BY 1;
--   -- должно быть 8 таблиц: addresses, branches, cities, couriers,
--   -- recipients, sender_clients, shipments, tariffs
-- =============================================================================

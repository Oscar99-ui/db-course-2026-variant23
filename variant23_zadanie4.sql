-- =============================================================================
-- ОПБД. Вариант 23 — Курьерская служба. Задание 4: продакшн-миграция (трекинг)
-- =============================================================================
-- Автор: Юрин Глеб Дмитриевич
-- Группа: РПО 25/5
-- СУБД: PostgreSQL 15+ (проверено на 17.4)
-- Предусловия: выполнены variant23_zadanie2.sql, variant23_zadanie3.sql,
--              желательно загружен seed_data.sql (чтобы миграция шла по живым данным).
--
-- ТРЕБОВАНИЕ ЗАКАЗЧИКА (п. 4 задания):
--   «Хотим трекинг по номеру — какой индекс / представление сделать?»
--
-- ПРОБЛЕМА «КАК БЫЛО» (подробно — docs/03_task4_production.md):
--   * tracking_number уже имел UNIQUE-индекс, но клиент вводит номер как
--     попало: строчными буквами, с пробелами и дефисами («ru 1000-01»).
--     Поиск «в лоб» по сырому полю такой ввод не находит, а обёртки вида
--     upper(...) вокруг колонки не дают использовать B-tree индекс.
--   * публичный трекинг нельзя было дать «напрямую по таблице»: в shipments
--     лежат цена, телефоны и паспортные ссылки — наружу им делать нечего.
--   * отчёт по срокам доставки считался по базовой таблице на лету.
--
-- РЕШЕНИЕ «КАК СТАЛО» (эта миграция):
--   1. tracking_number_normalized — GENERATED ALWAYS AS (...) STORED:
--      каноническая форма номера (только буквы/цифры, верхний регистр),
--      вычисляется самой БД при INSERT/UPDATE.
--   2. UNIQUE-индекс по нормализованному номеру (поиск равенства — B-tree,
--      в т.ч. для публичного трекинга) + составной индекс «номер+статус+дата».
--   3. Частичный индекс активных отправлений и индекс доставленных —
--      отчёты/мониторинг идут по маленьким подмножествам, а не по всей таблице.
--   4. updated_at + BEFORE-триггер: дата последнего изменения для трекинга.
--   5. v_public_tracking + fn_get_tracking_info(text): публичный трекинг,
--      который отдаёт ТОЛЬКО безопасные колонки (без цены и телефонов)
--      и принимает номер в любом оформлении.
--   6. mv_avg_delivery_by_cities — материализованное представление отчёта
--      из задания 3 с UNIQUE-индексом (обновление CONCURRENTLY, раз в N минут).
--
-- Миграция идемпотентна (IF NOT EXISTS / DROP TRIGGER IF EXISTS), её можно
-- запускать повторно. В реальном продакшене перед UNIQUE-индексом на п. 2
-- нужно выполнить проверочный запрос из комментариев внизу файла, а сами
-- индексы на большой таблице лучше создавать CONCURRENTLY вне транзакции.
-- =============================================================================

BEGIN;

-- Шаг 1. Нормализация трек-номера и updated_at -----------------------------------
ALTER TABLE shipments
    ADD COLUMN IF NOT EXISTS tracking_number_normalized TEXT
        GENERATED ALWAYS AS (upper(regexp_replace(tracking_number, '[^A-Za-z0-9]', '', 'g'))) STORED;

ALTER TABLE shipments
    ADD COLUMN IF NOT EXISTS updated_at TIMESTAMPTZ NOT NULL DEFAULT now();

COMMENT ON COLUMN shipments.tracking_number_normalized IS 'Канонический трек-номер для поиска: верхний регистр, без дефисов/пробелов (zad. 4).';
COMMENT ON COLUMN shipments.updated_at IS 'Дата последнего изменения отправления (ставит триггер trg_shipments_touch).';

-- Шаг 2. Индексы для трекинга и отчётов -------------------------------------------
-- Главный индекс задачи: поиск по нормализованному номеру.
CREATE UNIQUE INDEX IF NOT EXISTS idx_shipments_tracking_normalized
    ON shipments (tracking_number_normalized);

-- Трекинг-выборка целиком из одного индекса (номер + статус + дата создания).
CREATE INDEX IF NOT EXISTS idx_shipments_tracking_public
    ON shipments (tracking_number_normalized, current_status_id, created_at DESC);

-- Частичный индекс: только ещё не завершённые (не доставленные и не возвращённые).
CREATE INDEX IF NOT EXISTS idx_shipments_active_promised
    ON shipments (promised_by_at, current_status_id)
    WHERE delivered_at IS NULL AND returned_at IS NULL;

-- Частичный индекс доставленных: отчёт по срокам (зад. 3.2) без сканирования всей таблицы.
CREATE INDEX IF NOT EXISTS idx_shipments_delivered_report
    ON shipments (delivered_at, branch_from_id, branch_to_id)
    WHERE delivered_at IS NOT NULL;

-- История клиента и последняя смена статуса.
CREATE INDEX IF NOT EXISTS idx_shipments_recipient_created
    ON shipments (recipient_id, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_shipments_sender_created
    ON shipments (sender_client_id, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_history_changed_at
    ON shipment_status_history (changed_at DESC, shipment_id);

-- Шаг 3. updated_at при любом UPDATE ----------------------------------------------
CREATE OR REPLACE FUNCTION fn_shipments_touch()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
    NEW.updated_at := now();
    RETURN NEW;
END;
$$;
COMMENT ON FUNCTION fn_shipments_touch() IS 'BEFORE UPDATE: проставляет shipments.updated_at = now().';

DROP TRIGGER IF EXISTS trg_shipments_touch ON shipments;
CREATE TRIGGER trg_shipments_touch
BEFORE UPDATE ON shipments
FOR EACH ROW
EXECUTE FUNCTION fn_shipments_touch();

-- Шаг 4. Публичный трекинг: представление + функция -------------------------------
DROP VIEW IF EXISTS v_public_tracking;
CREATE VIEW v_public_tracking AS
SELECT
    s.tracking_number,
    s.tracking_number_normalized,
    st.status_name AS current_status,
    cf.city_name AS city_from,
    ct.city_name AS city_to,
    s.created_at,
    s.promised_by_at,
    s.updated_at,
    s.delivered_at,
    s.returned_at,
    (SELECT MAX(h.changed_at)
       FROM shipment_status_history h
      WHERE h.shipment_id = s.shipment_id) AS last_status_changed_at
FROM shipments s
JOIN shipment_statuses st ON st.status_id = s.current_status_id
LEFT JOIN addresses af ON af.address_id = s.sender_address_id
LEFT JOIN cities cf ON cf.city_id = af.city_id
JOIN addresses at ON at.address_id = s.recipient_address_id
JOIN cities ct ON ct.city_id = at.city_id;
COMMENT ON VIEW v_public_tracking IS 'Публичный трекинг БЕЗ цены, телефонов и паспортов: только номер, статус, города и даты.';

-- Функция трекинга: принимает «ru-1000 01», ищет по каноническому номеру
-- (поиск идёт по UNIQUE-индексу idx_shipments_tracking_normalized).
CREATE OR REPLACE FUNCTION fn_get_tracking_info(p_tracking_number TEXT)
RETURNS TABLE (
    tracking_number        TEXT,
    current_status         TEXT,
    city_from              TEXT,
    city_to                TEXT,
    created_at             TIMESTAMPTZ,
    promised_by_at         TIMESTAMPTZ,
    delivered_at           TIMESTAMPTZ,
    last_status_changed_at TIMESTAMPTZ
)
LANGUAGE sql
STABLE
AS $$
    SELECT
        v.tracking_number,
        v.current_status,
        v.city_from,
        v.city_to,
        v.created_at,
        v.promised_by_at,
        v.delivered_at,
        v.last_status_changed_at
    FROM v_public_tracking v
    WHERE v.tracking_number_normalized
          = upper(regexp_replace(p_tracking_number, '[^A-Za-z0-9]', '', 'g'));
$$;
COMMENT ON FUNCTION fn_get_tracking_info(TEXT) IS 'Публичный трекинг по номеру в любом оформлении (регистр/пробелы/дефисы не важны).';

-- Наружу — только функция (через API приложения), само представление не выдаём.
REVOKE ALL ON v_public_tracking FROM PUBLIC;
GRANT EXECUTE ON FUNCTION fn_get_tracking_info(TEXT) TO PUBLIC;

-- Шаг 5. Материализованный отчёт по срокам доставки -------------------------------
DROP MATERIALIZED VIEW IF EXISTS mv_avg_delivery_by_cities;
CREATE MATERIALIZED VIEW mv_avg_delivery_by_cities AS
SELECT
    cf.city_id AS city_from_id,
    ct.city_id AS city_to_id,
    cf.city_name AS city_from,
    ct.city_name AS city_to,
    COUNT(*) AS delivered_count,
    ROUND(AVG(EXTRACT(EPOCH FROM (s.delivered_at - s.created_at)) / 3600.0)::numeric, 2)
        AS avg_delivery_hours,
    ROUND(AVG(EXTRACT(EPOCH FROM (s.delivered_at - s.created_at)) / 86400.0)::numeric, 2)
        AS avg_delivery_days,
    MIN(s.delivered_at - s.created_at) AS min_delivery_interval,
    MAX(s.delivered_at - s.created_at) AS max_delivery_interval,
    ROUND(AVG(s.price_rub)::numeric, 2) AS avg_price_rub,
    SUM(s.price_rub) AS revenue_rub
FROM shipments s
JOIN addresses af ON af.address_id = s.sender_address_id
JOIN cities cf ON cf.city_id = af.city_id
JOIN addresses at ON at.address_id = s.recipient_address_id
JOIN cities ct ON ct.city_id = at.city_id
WHERE s.delivered_at IS NOT NULL
GROUP BY cf.city_id, ct.city_id, cf.city_name, ct.city_name;

-- UNIQUE-индекс нужен для REFRESH MATERIALIZED VIEW CONCURRENTLY.
CREATE UNIQUE INDEX idx_mv_avg_delivery_by_cities
    ON mv_avg_delivery_by_cities (city_from_id, city_to_id);

COMMENT ON MATERIALIZED VIEW mv_avg_delivery_by_cities IS 'Материализованный отчёт о сроках доставки по городам. Обновлять: REFRESH MATERIALIZED VIEW CONCURRENTLY mv_avg_delivery_by_cities; (по расписанию, напр. раз в 15 мин).';

COMMIT;

-- =============================================================================
-- Проверка после миграции (ручные запросы)
-- =============================================================================
-- 1) Трекинг работает на «грязном» вводе:
--      SELECT * FROM fn_get_tracking_info('ru 1000-01');
--      SELECT * FROM fn_get_tracking_info('RU100001');
--
-- 2) План должен использовать индекс, а не Seq Scan (на большой таблице):
--      EXPLAIN (ANALYZE, BUFFERS)
--      SELECT * FROM fn_get_tracking_info('RU100001');
--
-- 3) Перед созданием UNIQUE-индекса на настоящей большой базе сначала проверить
--    дубли нормализованной формы (в этом файле индекс уже создан — запрос для справки):
--      SELECT tracking_number_normalized, COUNT(*)
--        FROM shipments GROUP BY 1 HAVING COUNT(*) > 1;
--
-- 4) Отчёт материализованного представления:
--      SELECT * FROM mv_avg_delivery_by_cities ORDER BY delivered_count DESC;
--      REFRESH MATERIALIZED VIEW CONCURRENTLY mv_avg_delivery_by_cities;
--    (CONCURRENTLY нельзя выполнить внутри транзакции — запускать отдельным запросом.)
-- =============================================================================

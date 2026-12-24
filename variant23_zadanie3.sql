-- =============================================================================
-- ОПБД. Вариант 23 — Курьерская служба. Задание 3: бизнес-логика
-- =============================================================================
-- Автор: Юрин Глеб Дмитриевич
-- Группа: РПО 25/5
-- СУБД: PostgreSQL 15+ (проверено на 17.4)
-- Предусловие: выполнена variant23_zadanie2.sql (запуск — ПОСЛЕ неё).
--
-- ТРЕБОВАНИЕ ЗАКАЗЧИКА (п. 3 задания):
--   «Триггер: фиксировать каждое изменение статуса в журнал.
--    Отчёт: среднее время доставки по городам.
--    Курьер не видит стоимость отправления».
--
-- Реализованы все три механики (минимум требовался из двух):
--   3.1 Аудит       — триггеры пишут каждое создание/смену статуса в
--                     shipment_status_history + процедура смены статуса.
--   3.2 Отчёт       — представление v_report_avg_delivery_by_cities
--                     (+ дополнительные отчёты по курьерам и статусам).
--   3.3 Приватность — курьерские представления без цены (v_courier_shipments),
--                     маскирование телефонов (fn_mask_phone), роли и
--                     колоночные привилегии: у courier_viewer нет доступа
--                     к price_rub / declared_value_rub / паспорту.
-- =============================================================================

BEGIN;

-- Повторный запуск: пересоздаём только объекты этого файла.
DROP VIEW IF EXISTS v_public_tracking CASCADE;
DROP MATERIALIZED VIEW IF EXISTS mv_avg_delivery_by_cities CASCADE;
DROP VIEW IF EXISTS v_status_history_audit CASCADE;
DROP VIEW IF EXISTS v_courier_shipments CASCADE;
DROP VIEW IF EXISTS v_shipments_masked_for_analytics CASCADE;
DROP VIEW IF EXISTS v_report_courier_stats CASCADE;
DROP VIEW IF EXISTS v_report_status_counts CASCADE;
DROP VIEW IF EXISTS v_report_avg_delivery_by_cities CASCADE;

-- Роли для разграничения доступа (если ещё не созданы).
-- CREATE ROLE нельзя выполнять напрямую внутри PL/pgSQL DO-блока, поэтому EXECUTE.
DO $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'courier_viewer') THEN
        EXECUTE 'CREATE ROLE courier_viewer NOLOGIN';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'analyst_viewer') THEN
        EXECUTE 'CREATE ROLE analyst_viewer NOLOGIN';
    END IF;
END $$;

-- =============================================================================
-- 3.3 (служебная функция) Маскирование телефона: +7 (9xx) ***-**-34
-- =============================================================================
CREATE OR REPLACE FUNCTION fn_mask_phone(p_phone TEXT)
RETURNS TEXT
LANGUAGE sql
IMMUTABLE
AS $$
    SELECT CASE
        WHEN p_phone IS NULL THEN NULL
        WHEN p_phone ~ '^\+7\d{10}$'
            THEN regexp_replace(p_phone, '^(\+7\d{3})\d{5}(\d{2})$', '\1***-**-\2')
        ELSE p_phone
    END;
$$;
COMMENT ON FUNCTION fn_mask_phone(TEXT) IS 'Маскирует российский номер +7...: показывает код и последние 2 цифры.';

-- =============================================================================
-- 3.1 АУДИТ: функции и триггеры журнала статусов
-- =============================================================================

-- BEFORE-триггер: служебные даты и защита финальных статусов.
--   * при переходе в ACCEPTED_AT_BRANCH проставляет accepted_at;
--   * при переходе в DELIVERED проставляет delivered_at;
--   * при переходе в RETURNED проставляет returned_at;
--   * финальные статусы (DELIVERED/RETURNED/CANCELLED — см. поле is_final
--     и коды ниже) нельзя «откатить» назад другим статусом: ошибка 23514.
CREATE OR REPLACE FUNCTION fn_shipments_before_status_change()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
DECLARE
    v_old_code TEXT;
    v_new_code TEXT;
BEGIN
    SELECT status_code INTO v_new_code
      FROM shipment_statuses
     WHERE status_id = NEW.current_status_id;

    IF TG_OP = 'UPDATE' THEN
        SELECT status_code INTO v_old_code
          FROM shipment_statuses
         WHERE status_id = OLD.current_status_id;

        IF NEW.current_status_id IS DISTINCT FROM OLD.current_status_id
           AND v_old_code IN ('DELIVERED', 'RETURNED', 'CANCELLED') THEN
            RAISE EXCEPTION
                'Нельзя изменить финальный статус % отправления %',
                v_old_code, OLD.tracking_number
                USING ERRCODE = '23514'; -- check_violation
        END IF;
    END IF;

    IF v_new_code = 'ACCEPTED_AT_BRANCH' AND NEW.accepted_at IS NULL THEN
        NEW.accepted_at := now();
    ELSIF v_new_code = 'DELIVERED' AND NEW.delivered_at IS NULL THEN
        NEW.delivered_at := now();
    ELSIF v_new_code = 'RETURNED' AND NEW.returned_at IS NULL THEN
        NEW.returned_at := now();
    END IF;

    RETURN NEW;
END;
$$;
COMMENT ON FUNCTION fn_shipments_before_status_change() IS 'BEFORE-триггер статусов: даты accepted/delivered/returned + запрет выхода из финального статуса.';

DROP TRIGGER IF EXISTS trg_shipments_before_status ON shipments;
CREATE TRIGGER trg_shipments_before_status
BEFORE INSERT OR UPDATE OF current_status_id ON shipments
FOR EACH ROW
EXECUTE FUNCTION fn_shipments_before_status_change();

-- AFTER-триггер: собственно журнал аудита.
-- Пишет строку в shipment_status_history при создании отправления и при
-- каждой реальной смене статуса (повторная запись того же статуса игнорируется).
-- Вручную в историю писать не нужно и не следует: журнал пишет только триггер.
CREATE OR REPLACE FUNCTION fn_shipments_after_status_audit()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
DECLARE
    v_branch_id BIGINT;
BEGIN
    IF TG_OP = 'UPDATE' AND NEW.current_status_id = OLD.current_status_id THEN
        RETURN NEW; -- статус не менялся — дублировать запись в журнале не будем
    END IF;

    v_branch_id := COALESCE(NEW.branch_to_id, NEW.branch_from_id);

    INSERT INTO shipment_status_history
        (shipment_id, status_id, changed_by_courier_id, branch_id, location_city_id, comment)
    VALUES
        (NEW.shipment_id,
         NEW.current_status_id,
         NEW.courier_id,
         v_branch_id,
         (SELECT city_id FROM branches WHERE branch_id = v_branch_id),
         CASE WHEN TG_OP = 'INSERT'
              THEN 'Статус при создании отправления (триггер)'
              ELSE 'Изменение статуса (триггер)'
         END);

    RETURN NEW;
END;
$$;
COMMENT ON FUNCTION fn_shipments_after_status_audit() IS 'AFTER-триггер аудита: фиксирует каждое изменение статуса в shipment_status_history.';

DROP TRIGGER IF EXISTS trg_shipments_status_audit ON shipments;
CREATE TRIGGER trg_shipments_status_audit
AFTER INSERT OR UPDATE OF current_status_id ON shipments
FOR EACH ROW
EXECUTE FUNCTION fn_shipments_after_status_audit();

-- Процедура смены статуса для прикладного слоя:
--   CALL sp_change_shipment_status(p_shipment_id, 'IN_TRANSIT', p_courier_id, 'комментарий');
-- Проверяет код статуса и наличие отправления, обновляет статус (сработают
-- оба триггера выше) и при необходимости записывает комментарий в журнал.
CREATE OR REPLACE PROCEDURE sp_change_shipment_status(
    IN p_shipment_id    BIGINT,
    IN p_new_status_code TEXT,
    IN p_courier_id     BIGINT DEFAULT NULL,
    IN p_comment        TEXT   DEFAULT NULL
)
LANGUAGE plpgsql
AS $$
DECLARE
    v_status_id SMALLINT;
    v_current_id SMALLINT;
    v_updated INTEGER;
BEGIN
    SELECT status_id INTO v_status_id
      FROM shipment_statuses
     WHERE status_code = upper(p_new_status_code);

    IF v_status_id IS NULL THEN
        RAISE EXCEPTION 'Неизвестный код статуса: %', p_new_status_code;
    END IF;

    SELECT current_status_id INTO v_current_id
      FROM shipments
     WHERE shipment_id = p_shipment_id;

    IF v_current_id IS NULL THEN
        RAISE EXCEPTION 'Отправление не найдено: shipment_id=%', p_shipment_id;
    END IF;

    IF v_current_id = v_status_id THEN
        RAISE NOTICE 'Отправление % уже имеет статус % — ничего не меняем',
            p_shipment_id, upper(p_new_status_code);
        RETURN;
    END IF;

    UPDATE shipments
       SET current_status_id = v_status_id,
           courier_id = COALESCE(p_courier_id, courier_id)
     WHERE shipment_id = p_shipment_id;

    GET DIAGNOSTICS v_updated = ROW_COUNT;
    IF v_updated = 0 THEN
        RAISE EXCEPTION 'Отправление не найдено: shipment_id=%', p_shipment_id;
    END IF;

    IF p_comment IS NOT NULL THEN
        UPDATE shipment_status_history
           SET comment = p_comment
         WHERE history_id = (SELECT MAX(history_id)
                               FROM shipment_status_history
                              WHERE shipment_id = p_shipment_id);
    END IF;
END;
$$;
COMMENT ON PROCEDURE sp_change_shipment_status(BIGINT, TEXT, BIGINT, TEXT)
IS 'Смена статуса отправления по коду статуса; журнал пишет триггер, комментарий процедуры дописывается в последнюю запись журнала.';

-- =============================================================================
-- 3.2 ОТЧЁТ: среднее время доставки по городам (+ дополнительные отчёты)
-- =============================================================================
DROP VIEW IF EXISTS v_report_avg_delivery_by_cities;
CREATE VIEW v_report_avg_delivery_by_cities AS
SELECT
    cf.city_name AS city_from,
    ct.city_name AS city_to,
    COUNT(*)     AS delivered_count,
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
JOIN cities    cf ON cf.city_id    = af.city_id
JOIN addresses at ON at.address_id = s.recipient_address_id
JOIN cities    ct ON ct.city_id    = at.city_id
WHERE s.delivered_at IS NOT NULL
GROUP BY cf.city_name, ct.city_name
ORDER BY delivered_count DESC, city_from, city_to;
COMMENT ON VIEW v_report_avg_delivery_by_cities IS 'Отчёт по ТЗ 3.2: среднее (и мин/макс) время доставки по парам городов, только доставленные отправления.';

-- Дополнительный отчёт: нагрузка и штрафы по курьерам.
DROP VIEW IF EXISTS v_report_courier_stats;
CREATE VIEW v_report_courier_stats AS
SELECT
    c.courier_id,
    c.full_name AS courier_name,
    b.branch_name,
    COUNT(s.shipment_id) AS assigned_count,
    COUNT(*) FILTER (WHERE st.status_code = 'DELIVERED') AS delivered_count,
    COUNT(*) FILTER (WHERE st.status_code = 'IN_TRANSIT') AS in_transit_count,
    COUNT(*) FILTER (WHERE st.status_code = 'OUT_FOR_DELIVERY') AS out_for_delivery_count,
    ROUND(AVG(EXTRACT(EPOCH FROM (s.delivered_at - s.created_at)) / 3600.0)
          FILTER (WHERE s.delivered_at IS NOT NULL)::numeric, 2) AS avg_delivery_hours,
    COALESCE(f.fines_count, 0) AS fines_count,
    COALESCE(f.fines_sum_rub, 0) AS fines_sum_rub
FROM couriers c
JOIN branches b ON b.branch_id = c.branch_id
LEFT JOIN shipments s ON s.courier_id = c.courier_id
LEFT JOIN shipment_statuses st ON st.status_id = s.current_status_id
LEFT JOIN (
    SELECT courier_id, COUNT(*) AS fines_count, SUM(amount_rub) AS fines_sum_rub
      FROM fines
     WHERE courier_id IS NOT NULL
     GROUP BY courier_id
) f ON f.courier_id = c.courier_id
GROUP BY c.courier_id, c.full_name, b.branch_name, f.fines_count, f.fines_sum_rub;
COMMENT ON VIEW v_report_courier_stats IS 'Отчёт по курьерам: назначено/доставлено/в пути, среднее время доставки, штрафы.';

-- Дополнительный отчёт: распределение отправлений по текущим статусам.
DROP VIEW IF EXISTS v_report_status_counts;
CREATE VIEW v_report_status_counts AS
SELECT
    st.status_code,
    st.status_name,
    COUNT(s.shipment_id) AS shipments_count
FROM shipment_statuses st
LEFT JOIN shipments s ON s.current_status_id = st.status_id
GROUP BY st.status_code, st.status_name, st.status_id
ORDER BY st.status_id;
COMMENT ON VIEW v_report_status_counts IS 'Сколько отправлений сейчас находится в каждом статусе.';

-- =============================================================================
-- 3.3 ПРИВАТНОСТЬ: представления и привилегии
-- =============================================================================

-- Курьерская выборка: что нужно для доставки — БЕЗ цены, объявленной
-- ценности, паспорта отправителя и данных об оплате.
-- Телефон получателя курьеру нужен для доставки, поэтому он показан;
-- телефоны отправителя здесь намеренно замаскированы функцией.
CREATE VIEW v_courier_shipments AS
SELECT
    s.shipment_id,
    s.tracking_number,
    r.full_name  AS recipient_name,
    r.phone      AS recipient_phone,
    fn_mask_phone(sc.phone) AS sender_phone_masked,
    cf.city_name AS city_from,
    ct.city_name AS city_to,
    at.full_address AS recipient_address,
    s.weight_kg,
    st.status_name AS current_status,
    bf.branch_name AS branch_from,
    bt.branch_name AS branch_to,
    s.created_at,
    s.promised_by_at,
    s.client_notes
FROM shipments s
JOIN sender_clients sc ON sc.client_id = s.sender_client_id
JOIN recipients r ON r.recipient_id = s.recipient_id
JOIN shipment_statuses st ON st.status_id = s.current_status_id
LEFT JOIN addresses af ON af.address_id = s.sender_address_id
LEFT JOIN cities cf ON cf.city_id = af.city_id
JOIN addresses at ON at.address_id = s.recipient_address_id
JOIN cities ct ON ct.city_id = at.city_id
LEFT JOIN branches bf ON bf.branch_id = s.branch_from_id
LEFT JOIN branches bt ON bt.branch_id = s.branch_to_id;
COMMENT ON VIEW v_courier_shipments IS 'Курьерское представление: без price_rub, declared_value_rub, паспорта и оплат. Телефон отправителя замаскирован.';

-- Аналитическая выборка: телефоны замаскированы, паспорт не выбирается вообще,
-- цена доступна только роли analyst_viewer (агрегаты и выручка считаются по ней).
CREATE VIEW v_shipments_masked_for_analytics AS
SELECT
    s.shipment_id,
    s.tracking_number,
    sc.full_name AS sender_name,
    fn_mask_phone(sc.phone) AS sender_phone_masked,
    r.full_name AS recipient_name,
    fn_mask_phone(r.phone) AS recipient_phone_masked,
    cf.city_name AS city_from,
    ct.city_name AS city_to,
    st.status_name AS current_status,
    s.weight_kg,
    s.declared_value_rub,
    s.price_rub,
    s.payment_method,
    s.created_at,
    s.delivered_at
FROM shipments s
JOIN sender_clients sc ON sc.client_id = s.sender_client_id
JOIN recipients r ON r.recipient_id = s.recipient_id
JOIN shipment_statuses st ON st.status_id = s.current_status_id
LEFT JOIN addresses af ON af.address_id = s.sender_address_id
LEFT JOIN cities cf ON cf.city_id = af.city_id
JOIN addresses at ON at.address_id = s.recipient_address_id
JOIN cities ct ON ct.city_id = at.city_id;
COMMENT ON VIEW v_shipments_masked_for_analytics IS 'Аналитика: телефоны маскируются fn_mask_phone, паспортные данные не выбираются.';

-- Аудиторское представление журнала: предыдущий статус вычисляется окном LAG.
CREATE VIEW v_status_history_audit AS
SELECT
    h.history_id,
    s.tracking_number,
    LAG(cur.status_name) OVER (
        PARTITION BY h.shipment_id
        ORDER BY h.changed_at, h.history_id
    ) AS previous_status,
    cur.status_name AS new_status,
    h.changed_at,
    c.full_name AS changed_by_courier,
    b.branch_name,
    city.city_name AS location_city,
    h.comment
FROM shipment_status_history h
JOIN shipments s ON s.shipment_id = h.shipment_id
JOIN shipment_statuses cur ON cur.status_id = h.status_id
LEFT JOIN couriers c ON c.courier_id = h.changed_by_courier_id
LEFT JOIN branches b ON b.branch_id = h.branch_id
LEFT JOIN cities city ON city.city_id = h.location_city_id;
COMMENT ON VIEW v_status_history_audit IS 'Аудит статусов: трек-номер, было -> стало, кто, где и когда.';

-- Колоночные привилегии: роль курьера получает на базовую таблицу только
-- служебные колонки; колонки цены/ценности ей не выдаются вовсе.
REVOKE ALL ON shipments FROM courier_viewer;
GRANT SELECT (shipment_id, tracking_number, recipient_id, recipient_address_id,
              weight_kg, courier_id, current_status_id, created_at, promised_by_at)
    ON shipments TO courier_viewer;

GRANT SELECT ON v_courier_shipments TO courier_viewer;
GRANT SELECT ON v_shipments_masked_for_analytics TO analyst_viewer;
GRANT SELECT ON v_report_avg_delivery_by_cities TO analyst_viewer;
GRANT SELECT ON v_report_courier_stats TO analyst_viewer;
GRANT SELECT ON v_report_status_counts TO analyst_viewer;
GRANT SELECT ON v_status_history_audit TO analyst_viewer;

COMMIT;

-- =============================================================================
-- РУЧНАЯ ПРОВЕРКА (не выполняется автоматически — раскомментировать при желании)
-- =============================================================================
-- Отчёт по ТЗ:
--   SELECT * FROM v_report_avg_delivery_by_cities;
--
-- Журнал аудита после смены статусов в seed_data.sql:
--   SELECT * FROM v_status_history_audit ORDER BY changed_at LIMIT 20;
--
-- Смена статуса процедурой (создаст запись в журнале именно триггером;
-- подзапрос в аргументы CALL в PostgreSQL не допускается, поэтому id литералом —
-- shipment_id = 6 это RU100006 из seed_data.sql):
--   CALL sp_change_shipment_status(6, 'ACCEPTED_AT_BRANCH', NULL, 'Принято после проверки содержимого');
--
-- Проверка приватности курьера (команда с ценой должна завершиться ошибкой прав):
--   SET ROLE courier_viewer;
--   SELECT tracking_number, recipient_name, recipient_phone, recipient_address
--     FROM v_courier_shipments LIMIT 5;
--   -- SELECT price_rub FROM shipments LIMIT 1;  -- ERROR: permission denied
--   RESET ROLE;
-- =============================================================================

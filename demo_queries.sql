-- =============================================================================
-- ОПБД. Вариант 23 — Курьерская служба. Демо-запросы для защиты работы
-- =============================================================================
-- Автор: Юрин Глеб Дмитриевич, группа РПО 25/5
-- Предусловия: zadanie2 -> zadanie3 -> seed_data -> zadanie4 (все четыре шага).
-- Запуск: psql -d variant23_courier -v ON_ERROR_STOP=1 -f demo_queries.sql
-- Все запросы ниже только ЧИТАЮТ данные (ничего не меняют), их можно запускать
-- в любом порядке и сколько угодно раз.
-- =============================================================================

-- 1. ЗАДАНИЕ 3.2 — отчёт: среднее время доставки по городам -----------------------
SELECT * FROM v_report_avg_delivery_by_cities;

-- 2. Дополнительный отчёт по курьерам (нагрузка, сроки, штрафы) -------------------
SELECT * FROM v_report_courier_stats ORDER BY courier_id;

-- 3. Распределение отправлений по текущим статусам ------------------------------
SELECT * FROM v_report_status_counts;

-- 4. Журнал аудита статусов: видно, что строки написал именно триггер ----------
SELECT *
  FROM v_status_history_audit
 ORDER BY tracking_number, changed_at
 LIMIT 30;

-- 5. Что видит курьер (в списке колонок НЕТ цены — так задумано ТЗ 3.3) ---------
SELECT shipment_id, tracking_number, recipient_name, recipient_phone,
       recipient_address, current_status, weight_kg, promised_by_at
  FROM v_courier_shipments
 ORDER BY shipment_id;

-- 6. Маскирование телефонов для аналитики ----------------------------------------
SELECT shipment_id, tracking_number,
       sender_phone_masked, recipient_phone_masked, price_rub
  FROM v_shipments_masked_for_analytics
 ORDER BY shipment_id;

-- 7. ЗАДАНИЕ 4 — публичный трекинг по «грязному» номеру --------------------------
SELECT * FROM fn_get_tracking_info('RU100001');
SELECT * FROM fn_get_tracking_info('ru 1000-02');   -- нижний регистр + пробел: найдётся
SELECT * FROM fn_get_tracking_info(' RU-1000-03 '); -- дефисы и пробелы: найдётся

-- 8. Материализованный отчёт сроков доставки (задание 4) --------------------------
SELECT * FROM mv_avg_delivery_by_cities ORDER BY delivered_count DESC;

-- 9. Оплаты, штрафы и возвраты по отправлениям -----------------------------------
SELECT s.tracking_number,
       s.price_rub,
       COALESCE(SUM(p.amount_rub) FILTER (WHERE p.payment_status = 'paid'), 0) AS paid_rub,
       COUNT(f.fine_id) AS fines_count,
       r.return_status,
       r.return_reason
  FROM shipments s
  LEFT JOIN payments p ON p.shipment_id = s.shipment_id
  LEFT JOIN fines f ON f.shipment_id = s.shipment_id
  LEFT JOIN returns r ON r.shipment_id = s.shipment_id
 GROUP BY s.tracking_number, s.price_rub, r.return_status, r.return_reason
 ORDER BY s.tracking_number;

-- 10. План запроса трекинга (на большой таблице — Index Scan, не Seq Scan) ------
EXPLAIN (ANALYZE, BUFFERS)
SELECT * FROM fn_get_tracking_info('RU100001');

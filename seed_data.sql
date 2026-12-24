-- =============================================================================
-- ОПБД. Вариант 23 — Курьерская служба. Демо-данные (seed)
-- =============================================================================
-- Автор: Юрин Глеб Дмитриевич, группа РПО 25/5
-- Группа: РПО 25/5
-- Предусловия: выполнены variant23_zadanie2.sql и variant23_zadanie3.sql
-- (триггеры нужны, чтобы история статусов заполнилась сама при UPDATE ниже).
--
-- Запуск ОДИН раз на пустой БД:
--   psql -d variant23_courier -v ON_ERROR_STOP=1 -f seed_data.sql
-- Чтобы запустить заново — повторно выполнить zadanie2.sql и zadanie3.sql.
--
-- Даты заданы относительно now(), поэтому отчёт о среднем времени доставки
-- выглядит осмысленно в день любого запуска.
-- Явные id в INSERT ... OVERRIDING SYSTEM VALUE нужны только этому seed-файлу,
-- чтобы связи между строками читались прямо (в обычной работе id выдаёт БД).
-- =============================================================================

BEGIN;

-- Города -------------------------------------------------------------------------
INSERT INTO cities (city_id, city_name, region, country) OVERRIDING SYSTEM VALUE VALUES
    (1, 'Москва',          'Москва',            'Россия'),
    (2, 'Санкт-Петербург', 'Санкт-Петербург',   'Россия'),
    (3, 'Казань',          'Татарстан',         'Россия'),
    (4, 'Екатеринбург',    'Свердловская обл.', 'Россия'),
    (5, 'Пермь',           'Пермский край',     'Россия'),
    (6, 'Новосибирск',     'Новосибирская обл.', 'Россия');

-- Филиалы --------------------------------------------------------------------------
INSERT INTO branches (branch_id, branch_name, city_id, address, phone, opened_on) OVERRIDING SYSTEM VALUE VALUES
    (1, 'Москва — Центральный',        1, 'г. Москва, ул. Тверская, д. 10',        '+74950000001', '2019-03-01'),
    (2, 'Санкт-Петербург — Северный',  2, 'г. Санкт-Петербург, Невский пр., д. 20', '+78120000002', '2019-06-15'),
    (3, 'Казань — Центральный',        3, 'г. Казань, ул. Баумана, д. 15',          '+78430000003', '2020-02-10'),
    (4, 'Пермь — Центральный',         5, 'г. Пермь, ул. Мира, д. 4',               '+73420000004', '2021-01-20'),
    (5, 'Екатеринбург — Центральный',  4, 'г. Екатеринбург, ул. Малышева, д. 8',    '+73430000005', '2021-09-01');

-- Адреса ---------------------------------------------------------------------------
INSERT INTO addresses (address_id, city_id, street, house, apartment, postal_code) OVERRIDING SYSTEM VALUE VALUES
    (1,  1, 'ул. Тверская',              '10', '5',   '125009'),
    (2,  2, 'Невский пр.',               '20', '12',  '191186'),
    (3,  2, 'ул. Ленина',                '3',  NULL,  '191011'),
    (4,  1, 'ул. Арбат',                 '7',  '21',  '119002'),
    (5,  3, 'ул. Баумана',               '15', NULL,  '420111'),
    (6,  1, 'Ленинградский просп.',      '25', '8',   '125040'),
    (7,  5, 'ул. Мира',                  '4',  '3',   '614000'),
    (8,  4, 'ул. Малышева',              '8',  '17',  '620014'),
    (9,  5, 'Комсомольский просп.',      '12', '6',   '614000'),
    (10, 4, 'ул. Ленина',                '21', NULL,  '620000'),
    (11, 3, 'ул. Пушкина',               '9',  '2',   '420015'),
    (12, 2, 'ул. Рубинштейна',           '6',  '10',  '191002'),
    (13, 1, 'Кутузовский просп.',        '18', '44',  '121165');

-- Клиенты-отправители ----------------------------------------------------------------
INSERT INTO sender_clients (client_id, full_name, phone, email, passport_series, passport_number, discount_percent) OVERRIDING SYSTEM VALUE VALUES
    (1, 'Иванов Иван Иванович',     '+79150000001', 'ivanov@example.ru',  '4509', '123456', 0),
    (2, 'Петрова Анна Сергеевна',   '+79150000002', 'petrova@example.ru', '1908', '654321', 10),
    (3, 'Сидоров Дмитрий Олегович', '+79150000003', 'sidorov@example.ru', NULL,   NULL,     0),
    (4, 'Козлова Мария Владимировна','+79150000004','kozlova@example.ru', '2715', '112233', 5);

-- Получатели --------------------------------------------------------------------------
INSERT INTO recipients (recipient_id, full_name, phone, email, default_city_id) OVERRIDING SYSTEM VALUE VALUES
    (1, 'Смирнова Ольга Павловна',  '+79260000001', 'smirnova@example.ru', 2),
    (2, 'Орлов Игорь Николаевич',   '+79260000002', 'orlov@example.ru',    1),
    (3, 'Галеева Алина Рамилевна',  '+79260000003', 'galeeva@example.ru',  3),
    (4, 'Новиков Петр Андреевич',   '+79260000004', 'novikov@example.ru',  4),
    (5, 'Лебедева Елена Викторовна','+79260000005', 'lebedeva@example.ru', 5);

-- Курьеры ------------------------------------------------------------------------------
INSERT INTO couriers (courier_id, full_name, phone, email, branch_id, vehicle_type, hired_at) OVERRIDING SYSTEM VALUE VALUES
    (1, 'Волков Артем Сергеевич',  '+79110000001', 'volkov@example.ru',  1, 'car',  '2022-04-01'),
    (2, 'Медведев Кирилл Игоревич','+79110000002', 'medvedev@example.ru',2, 'bike', '2023-01-15'),
    (3, 'Сафин Тимур Рустемович',  '+79110000003', 'safin@example.ru',   3, 'bike', '2022-11-07'),
    (4, 'Попов Никита Олегович',   '+79110000004', 'popov@example.ru',   4, 'car',  '2023-05-20'),
    (5, 'Егоров Всеволод Павлович','+79110000005', 'egorov@example.ru',  5, 'foot', '2024-02-12');

-- Маршруты: цена = base + price_per_kg * вес (см. tariffs) --------------------------------
INSERT INTO routes (route_id, from_city_id, to_city_id, distance_km, estimated_hours) OVERRIDING SYSTEM VALUE VALUES
    (1, 1, 2, 705,  11),
    (2, 2, 1, 705,  11),
    (3, 1, 3, 815,  13),
    (4, 3, 1, 815,  13),
    (5, 5, 4, 302,  5),
    (6, 4, 5, 302,  5),
    (7, 5, 3, 510,  8),
    (8, 2, 3, 1810, 28);

-- Тарифы -----------------------------------------------------------------------------------
INSERT INTO tariffs (tariff_id, tariff_name, from_city_id, to_city_id, min_weight_kg, max_weight_kg,
                     base_price_rub, price_per_kg_rub) OVERRIDING SYSTEM VALUE VALUES
    (1, 'Москва — Санкт-Петербург, до 5 кг',   1, 2, 0, 5,  290, 40),
    (2, 'Москва — Санкт-Петербург, 5–30 кг',   1, 2, 5, 30, 450, 35),
    (3, 'Санкт-Петербург — Москва, до 5 кг',   2, 1, 0, 5,  290, 40),
    (4, 'Санкт-Петербург — Москва, 5–30 кг',   2, 1, 5, 30, 450, 35),
    (5, 'Казань — Москва, до 5 кг',            3, 1, 0, 5,  310, 42),
    (6, 'Москва — Казань, до 5 кг',            1, 3, 0, 5,  310, 42),
    (7, 'Пермь — Екатеринбург, до 5 кг',       5, 4, 0, 5,  240, 30),
    (8, 'Екатеринбург — Пермь, до 5 кг',       4, 5, 0, 5,  240, 30),
    (9, 'Санкт-Петербург — Казань, до 5 кг',   2, 3, 0, 5,  520, 60);

-- Отправления (все создаются в статусе CREATED — триггер напишет первую строку журнала) -----
INSERT INTO shipments
    (shipment_id, tracking_number, sender_client_id, recipient_id,
     sender_address_id, recipient_address_id, branch_from_id, branch_to_id,
     courier_id, route_id, tariff_id, current_status_id,
     weight_kg, declared_value_rub, price_rub, payment_method,
     created_at, promised_by_at, client_notes)
OVERRIDING SYSTEM VALUE VALUES
    (1, 'RU100001', 1, 1, 1,  2,  1, 2, NULL, 1, 1,
     (SELECT status_id FROM shipment_statuses WHERE status_code = 'CREATED'),
     2.500, 5000, 390.00, 'card', now() - interval '6 days 4 hours', now() - interval '1 day',
     'Осторожно, хрупкий груз'),
    (2, 'RU100002', 2, 2, 3,  4,  2, 1, NULL, 2, 4,
     (SELECT status_id FROM shipment_statuses WHERE status_code = 'CREATED'),
     12.000, 20000, 870.00, 'online', now() - interval '3 days 2 hours', now() - interval '1 day', NULL),
    (3, 'RU100003', 3, 2, 5,  4,  3, 1, NULL, 4, 5,
     (SELECT status_id FROM shipment_statuses WHERE status_code = 'CREATED'),
     0.800, 1000, 343.60, 'cash', now() - interval '1 day 6 hours', now() + interval '2 days',
     'Позвонить получателю перед доставкой'),
    (4, 'RU100004', 4, 3, 13, 11, 1, 3, NULL, 3, 6,
     (SELECT status_id FROM shipment_statuses WHERE status_code = 'CREATED'),
     3.200, 7000, 444.40, 'card', now() - interval '12 hours', now() + interval '1 day', NULL),
    (5, 'RU100005', 1, 4, 7,  8,  4, 5, NULL, 5, 7,
     (SELECT status_id FROM shipment_statuses WHERE status_code = 'CREATED'),
     4.000, 3000, 360.00, 'cash', now() - interval '2 days 8 hours', now() - interval '12 hours', NULL),
    (6, 'RU100006', 3, 5, 10, 9,  5, 4, NULL, 6, 8,
     (SELECT status_id FROM shipment_statuses WHERE status_code = 'CREATED'),
     1.500, 2000, 285.00, 'online', now() - interval '5 hours', now() + interval '3 days',
     'Отправление ждёт передачи курьеру'),
    (7, 'RU100007', 1, 1, 1,  2,  1, 2, NULL, 1, 1,
     (SELECT status_id FROM shipment_statuses WHERE status_code = 'CREATED'),
     1.200, 4000, 338.00, 'card', now() - interval '9 days', now() - interval '4 days', NULL),
    (8, 'RU100008', 2, 3, 3,  11, 2, 3, NULL, 8, 9,
     (SELECT status_id FROM shipment_statuses WHERE status_code = 'CREATED'),
     2.000, 15000, 640.00, 'card', now() - interval '4 days 1 hour', now() - interval '1 day', NULL);

-- Движение статусов: каждое обновление пишет строку в журнал именно ТРИГГЕР.
-- Условие по is_final защищает от повторного запуска seed поверх финальных статусов.
UPDATE shipments
   SET current_status_id = (SELECT status_id FROM shipment_statuses WHERE status_code = 'ACCEPTED_AT_BRANCH')
 WHERE shipment_id IN (1, 2, 3, 4, 5, 7, 8)
   AND current_status_id IN (SELECT status_id FROM shipment_statuses WHERE is_final = FALSE);

UPDATE shipments
   SET current_status_id = (SELECT status_id FROM shipment_statuses WHERE status_code = 'IN_TRANSIT')
 WHERE shipment_id IN (1, 2, 3, 4, 5, 7, 8)
   AND current_status_id IN (SELECT status_id FROM shipment_statuses WHERE is_final = FALSE);

-- Курьер назначается в момент «выехал к получателю» (именно его увидит и журнал аудита).
UPDATE shipments
   SET current_status_id = (SELECT status_id FROM shipment_statuses WHERE status_code = 'OUT_FOR_DELIVERY'),
       courier_id = 2
 WHERE shipment_id = 1
   AND current_status_id IN (SELECT status_id FROM shipment_statuses WHERE is_final = FALSE);
UPDATE shipments
   SET current_status_id = (SELECT status_id FROM shipment_statuses WHERE status_code = 'OUT_FOR_DELIVERY'),
       courier_id = 1
 WHERE shipment_id = 2
   AND current_status_id IN (SELECT status_id FROM shipment_statuses WHERE is_final = FALSE);
UPDATE shipments
   SET current_status_id = (SELECT status_id FROM shipment_statuses WHERE status_code = 'OUT_FOR_DELIVERY'),
       courier_id = 3
 WHERE shipment_id = 4
   AND current_status_id IN (SELECT status_id FROM shipment_statuses WHERE is_final = FALSE);
UPDATE shipments
   SET current_status_id = (SELECT status_id FROM shipment_statuses WHERE status_code = 'OUT_FOR_DELIVERY'),
       courier_id = 5
 WHERE shipment_id = 5
   AND current_status_id IN (SELECT status_id FROM shipment_statuses WHERE is_final = FALSE);
UPDATE shipments
   SET current_status_id = (SELECT status_id FROM shipment_statuses WHERE status_code = 'OUT_FOR_DELIVERY'),
       courier_id = 3
 WHERE shipment_id = 8
   AND current_status_id IN (SELECT status_id FROM shipment_statuses WHERE is_final = FALSE);

UPDATE shipments
   SET current_status_id = (SELECT status_id FROM shipment_statuses WHERE status_code = 'DELIVERED')
 WHERE shipment_id IN (1, 2, 5, 8)
   AND current_status_id IN (SELECT status_id FROM shipment_statuses WHERE is_final = FALSE);

UPDATE shipments
   SET current_status_id = (SELECT status_id FROM shipment_statuses WHERE status_code = 'RETURNED')
 WHERE shipment_id = 7
   AND current_status_id IN (SELECT status_id FROM shipment_statuses WHERE is_final = FALSE);

-- Оплаты -----------------------------------------------------------------------------------
INSERT INTO payments (shipment_id, payer_client_id, amount_rub, payment_method, payment_status, external_receipt_no, paid_at) VALUES
    (1, 1, 390.00, 'card',   'paid',     'RCPT-100001', now() - interval '6 days'),
    (2, 2, 870.00, 'online', 'paid',     'RCPT-100002', now() - interval '3 days'),
    (3, 3, 343.60, 'cash',   'pending',  NULL,          NULL),
    (4, 4, 444.40, 'card',   'paid',     'RCPT-100004', now() - interval '10 hours'),
    (5, 1, 360.00, 'cash',   'paid',     'RCPT-100005', now() - interval '2 days'),
    (6, 3, 285.00, 'online', 'pending',  NULL,          NULL),
    (7, 1, 338.00, 'card',   'refunded', 'RCPT-100007', now() - interval '9 days'),
    (8, 2, 640.00, 'card',   'paid',     'RCPT-100008', now() - interval '4 days');

-- Штрафы -------------------------------------------------------------------------------------
INSERT INTO fines (courier_id, shipment_id, fine_reason, amount_rub, issued_at, paid_at) VALUES
    (2, 1, 'Доставлено с опозданием относительно обещанного срока', 500.00, now() - interval '1 day', NULL),
    (3, 4, 'Жалоба получателя на грубое общение курьера',          1000.00, now() - interval '2 hours', now());

-- Возврат по отправлению RU100007 (даты берём из самого отправления) ---------------------------
INSERT INTO returns (shipment_id, return_reason, return_cost_rub, return_status, initiated_at, completed_at)
SELECT 7,
       'Получатель отказался от получения отправления',
       338.00,
       'completed',
       returned_at - interval '1 day',
       returned_at
  FROM shipments
 WHERE shipment_id = 7;

-- Сдвинуть identity-последовательности за максимальные явные id, иначе первый
-- обычный INSERT без id после seed получит уже занятый номер.
SELECT setval(pg_get_serial_sequence('cities', 'city_id'),                 (SELECT MAX(city_id) FROM cities));
SELECT setval(pg_get_serial_sequence('branches', 'branch_id'),             (SELECT MAX(branch_id) FROM branches));
SELECT setval(pg_get_serial_sequence('addresses', 'address_id'),           (SELECT MAX(address_id) FROM addresses));
SELECT setval(pg_get_serial_sequence('sender_clients', 'client_id'),       (SELECT MAX(client_id) FROM sender_clients));
SELECT setval(pg_get_serial_sequence('recipients', 'recipient_id'),         (SELECT MAX(recipient_id) FROM recipients));
SELECT setval(pg_get_serial_sequence('couriers', 'courier_id'),             (SELECT MAX(courier_id) FROM couriers));
SELECT setval(pg_get_serial_sequence('routes', 'route_id'),                 (SELECT MAX(route_id) FROM routes));
SELECT setval(pg_get_serial_sequence('tariffs', 'tariff_id'),               (SELECT MAX(tariff_id) FROM tariffs));
SELECT setval(pg_get_serial_sequence('shipments', 'shipment_id'),           (SELECT MAX(shipment_id) FROM shipments));
SELECT setval(pg_get_serial_sequence('shipment_status_history', 'history_id'), (SELECT MAX(history_id) FROM shipment_status_history));
SELECT setval(pg_get_serial_sequence('payments', 'payment_id'),             (SELECT MAX(payment_id) FROM payments));
SELECT setval(pg_get_serial_sequence('fines', 'fine_id'),                   (SELECT MAX(fine_id) FROM fines));
SELECT setval(pg_get_serial_sequence('returns', 'return_id'),               (SELECT MAX(return_id) FROM returns));

COMMIT;

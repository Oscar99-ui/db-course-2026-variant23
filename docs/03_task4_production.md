# Вариант 23 — Пункт 4 (продакшн): трекинг по номеру, diff «было → стало»

Автор: **Юрин Глеб Дмитриевич**, группа **РПО 25/5**.
Миграция: `variant23_zadanie4.sql` (применяется после заданий 2, 3 и seed).

Вопрос заказчика: *«Хотим трекинг по номеру — какой индекс / представление сделать?»*

## 1. Как было и почему это не работало

| Проблема | Проявление на схеме после заданий 2–3 |
|---|---|
| Номер вводят «как попало» | `tracking_number` уже имел UNIQUE-индекс, но клиент пишет `ru 1000-01` или `RU-100001` — равенство с сырым значением не срабатывает |
| Попытка лечить поиск функциями | `upper(tracking_number) = upper($1)` не использует B-tree индекс: индекс построен по колонке, а не по выражению |
| Публичный доступ к таблице | В `shipments` лежат цена, объявленная ценность и ссылки на персональные данные — отдавать эту таблицу наружу нельзя |
| Отчёт по срокам на лету | `v_report_avg_delivery_by_cities` каждый раз группирует всю таблицу доставленных отправлений |
| Нет даты последнего изменения | На странице трекинга нечего показать, кроме текущего статуса |

## 2. Как стало (diff по объектам)

```diff
 shipments
+    tracking_number_normalized TEXT
+        GENERATED ALWAYS AS (upper(regexp_replace(tracking_number, '[^A-Za-z0-9]', '', 'g'))) STORED
+    updated_at TIMESTAMPTZ NOT NULL DEFAULT now()

-индекс: только UNIQUE по «сырому» tracking_number
+CREATE UNIQUE INDEX idx_shipments_tracking_normalized
+    ON shipments (tracking_number_normalized);
+CREATE INDEX idx_shipments_tracking_public
+    ON shipments (tracking_number_normalized, current_status_id, created_at DESC);
+CREATE INDEX idx_shipments_active_promised
+    ON shipments (promised_by_at, current_status_id)
+    WHERE delivered_at IS NULL AND returned_at IS NULL;
+CREATE INDEX idx_shipments_delivered_report
+    ON shipments (delivered_at, branch_from_id, branch_to_id)
+    WHERE delivered_at IS NOT NULL;

-триггер на updated_at отсутствует
+CREATE TRIGGER trg_shipments_touch BEFORE UPDATE ON shipments
+    ... NEW.updated_at := now();

-публичного трекинга нет
+CREATE VIEW v_public_tracking AS ... -- только номер, статус, города, даты
+CREATE FUNCTION fn_get_tracking_info(p_tracking_number TEXT) ...
+REVOKE ALL ON v_public_tracking FROM PUBLIC;
+GRANT EXECUTE ON FUNCTION fn_get_tracking_info(TEXT) TO PUBLIC;

-отчёт только живым представлением
+CREATE MATERIALIZED VIEW mv_avg_delivery_by_cities AS ...;
+CREATE UNIQUE INDEX idx_mv_avg_delivery_by_cities ON mv_avg_delivery_by_cities (city_from_id, city_to_id);
```

## 3. Почему именно так

**Нормализация номера — генерируемой колонкой, а не функцией в запросе.**
`tracking_number_normalized` вычисляется самой БД при каждой записи и хранится
на диске. Поэтому обычное сравнение `tracking_number_normalized = 'RU100001'`
сопоставляет значение с колонкой напрямую и обслуживается B-tree индексом
(поиск равенства — логарифмическое время вместо полного сканирования таблицы).
Формула одна на всю систему: верхний регистр латиницы + только буквы и цифры,
без дефисов и пробелов. Ввод `ru 1000-02`, `' RU-1000-03 '` и `RU100002` приводят
к одному ключу.

**UNIQUE на нормализованной форме.** Два разных «сырых» номера, сводящиеся к
одному каноническому (`RU-100001` и `RU100001`), после миграции не смогут
существовать одновременно: построение индекса на грязной большой базе упадёт
и тем самым покажет дубли. Перед миграцией на настоящей базе сначала выполняют
проверку (она есть комментарием в `variant23_zadanie4.sql`):

```sql
SELECT tracking_number_normalized, COUNT(*)
  FROM shipments GROUP BY 1 HAVING COUNT(*) > 1;
```

**Публичное представление вместо таблицы.** `v_public_tracking` отдаёт только
номер, статус, города и даты — ни цены, ни телефонов, ни адресов. А наружу
выдаётся только функция `fn_get_tracking_info(text)` (вызов из приложения/API):
публичному клиенту прямой доступ к данным БД вообще не нужен.

**Частичные индексы.** Активные отправления (`delivered_at IS NULL AND returned_at IS NULL`)
и доставленные — маленькие подмножества большой таблицы. Индексы только на них
занимают меньше места и целиком помещаются в кэш: мониторинг просрочек и отчёт
по срокам не сканируют всю историю.

**Материализованное представление отчёта.** Отчёт из задания 3.2 считается на лету;
после миграции его результат лежит в `mv_avg_delivery_by_cities` с UNIQUE-индексом
по паре городов. Обновление — по расписанию (job-om) раз в 15 минут:

```sql
REFRESH MATERIALIZED VIEW CONCURRENTLY mv_avg_delivery_by_cities;
```

`CONCURRENTLY` не блокирует чтение отчёта во время обновления (для этого и нужен
UNIQUE-индекс на материализованном представлении). Платой является устаревание
отчёта максимум на период обновления — для управленческого отчёта это приемлемо,
а живой статус трекинга при этом всегда берётся из базовой таблицы, а не из MV.

## 4. Проверка на демо-данных

```sql
SELECT * FROM fn_get_tracking_info('RU100001');
-- RU100001 | Доставлено | Москва | Санкт-Петербург | ...

SELECT * FROM fn_get_tracking_info('ru 1000-02');    -- было бы пусто без нормализации
SELECT * FROM fn_get_tracking_info(' RU-1000-03 '); -- дефисы и пробелы не мешают
```

Честная оговорка: на демо-базе из 8 отправлений `EXPLAIN ANALYZE` покажет
**Seq Scan** — планировщик правильно выбирает последовательное чтение, когда
таблица целиком в одной странице. Индекс начинает выигрывать, когда таблица
вырастет до тысяч/миллионов строк: тогда поиск по ключу читает несколько
страниц индекса вместо всей таблицы. Именно поэтому индекс строится «на вырост»,
а не потому, что на восьми строках он ускорит запрос.

## 5. Порядок внедрения этой миграции в реальный продакшен

1. Выполнить проверочный запрос на дубли нормализованной формы (см. §3).
2. Применить `variant23_zadanie4.sql` (на демо она идемпотентна и в транзакции;
   на большой боевой базе индексы лучше создавать `CREATE INDEX CONCURRENTLY`
   отдельными запросами вне транзакции, чтобы не блокировать записи).
3. После миграции — `ANALYZE shipments;` и контроль в `pg_stat_user_indexes`.
4. Настроить расписание `REFRESH MATERIALIZED VIEW CONCURRENTLY` (pg_cron или
   внешний планировщик приложения).
5. Дальнейшее развитие при росте: партиционирование `shipments` и
   `shipment_status_history` по месяцам создания, `pg_trgm`-индекс для поиска
   по фрагменту номера. В рамках задания 4 они не делаются: задача — трекинг
   по полному номеру, и он закрыт индексом + представлением.

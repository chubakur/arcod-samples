# 053 — Витрина продаж: CSV → ClickHouse

Пайплайн отчёта: CSV приезжает в S3, консьюмер разбирает его и пишет строки
заказов в ClickHouse, типизированный select агрегирует их по регионам, а
выгрузка кладёт тот же агрегат обратно в S3. Строки в ClickHouse — append-only,
поэтому повторная доставка сообщения не роняет консьюмер, а отчёт обязан
считать заказы через DISTINCT.

Это не «сервис + kv»: в работе **четыре внешние системы** (MySQL, Redis-очередь,
S3, ClickHouse) и **фоновый консьюмер**, а HTTP-ответ не ждёт ни одной строки
аналитики.

## Поток

1. `POST /v1/uploads` кладёт CSV в S3, пишет строку Upload в MySQL и
   публикует `ingest` — публикация уходит outbox-транзакцией.
2. Консьюмер `ingest` читает объект, проверяет заголовок
   `order_id,region,amount,at`, аппендит по строке на валидную запись и
   пишет `lines`/`failed` в Upload. Битая строка считается, а не валит файл.
3. `GET /v1/uploads/:id/report` — типизированный `io.olapSelect`:
   `groupBy: [region]`, `count(orderId, distinct)` и `sum(amount)`.
   Никакого SQL в теле: колонки проверяются по типу записи до сети.
4. `POST /v1/uploads/:id/export` пишет агрегат CSV в S3
   (`reports/<id>.csv`), `GET /v1/uploads/:id/export.csv` отдаёт те же байты
   через сервис.
5. `POST /v1/admin/reingest/:id` публикует тот же upload ещё раз: аппенд
   at-least-once, поэтому `orders` остаётся прежним (DISTINCT), а `revenue`
   честно вырастет — `sum` не идемпотентен, и README об этом говорит прямо.

## Компонент → provider

| Компонент | Capability | Provider | Как объявлен |
|-----------|------------|----------|--------------|
| Upload: ключ, статус, lines/failed | `sql` | mysql | `bind store -> mysql(host: "db", port: 3306)` |
| Очередь `ingest` | `queue` | redis | `bind tasks -> redis(host: "queue", port: 6379)` |
| CSV и CSV-отчёт | `blob` | s3 | `bind files -> s3(host: "s3", port: 9000)` |
| Строки заказов и агрегаты | `olap` | clickhouse | `bind events -> clickhouse` |
| Идентификаторы | `ids` | local | `bind uuid -> local` |

DDL таблицы `OrderEvent` пишет сам `arcod build`:
`.arcod/build/clickhouse/schema.sql` содержит
`TTL toDateTime("at") + INTERVAL 90 DAY` и `ORDER BY ("at")`; типы
`int → Int64`, `datetime → DateTime64(3)`. `arcod migrate --olap-url …`
создаёт таблицы по HTTP 8123. `smoke.sh` применяет этот файл сам — через
`clickhouse-client` внутри контейнера, потому что `build` на хосте запускается
раньше, чем у ClickHouse появляется адрес, и без этого на чистых данных
консьюмер падает с `Table default.OrderEvent does not exist`.

## API

| Метод и путь | Что делает |
|--------------|-----------|
| `POST /v1/uploads` | CSV в S3 + строка Upload, 201 и `queued` |
| `GET /v1/uploads/:id` | статус, число валидных и битых строк |
| `GET /v1/uploads/:id/report` | агрегат из ClickHouse по регионам |
| `POST /v1/uploads/:id/export` | агрегат → `reports/<id>.csv` в S3 |
| `GET /v1/uploads/:id/export.csv` | тот же CSV через сервис |
| `POST /v1/admin/reingest/:id` | повторная публикация (проверка at-least-once) |

## Запуск

```bash
arcod check
arcod build --impl --port 8095
docker compose -f .arcod/build/docker-compose.yml up -d --wait
./smoke.sh
```

`smoke.sh` сам поднимает compose, отправляет CSV с одной битой строкой,
проверяет агрегат `eu 2/2000, us 1/2500`, выгрузку в S3 и повторный ingest
(`DISTINCT orders` не растёт), плюс 400 на пустое имя и 404 на чужой id.

## Впечатления от Arc

- `olap` действительно закрывает «аналитику без SQL в теле»: `groupBy` +
  `metrics` — это ровно тот запрос, который нужен витрине, а неизвестная
  колонка — 400 до сети, а не 500 от ClickHouse.
- Найден баг: `ttl: 90d` превращался в `TTL toDateTime("at")` без
  `INTERVAL`, то есть удалял исторические строки сразу. Исправлено в
  `chubakur/arcod` (коммит `db2c880`), здесь проверяется DDL.
- Ещё одна честная граница: append at-least-once, поэтому только
  `count(DISTINCT orderId)` безопасен; `sum(amount)` после повторной
  доставки завышается. Для дедупликации суммы нужен unique row id и raw SQL
  (W054), и это записано в README, а не спрятано.

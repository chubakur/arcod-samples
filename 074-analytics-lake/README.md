# 074 — Analytics Lake

Пайплайн продуктовой аналитики: SDK присылает пачки событий, шлюз
дедуплицирует их и складывает сырой NDJSON в S3, Go-нормализатор чистит пачку
и оставляет указатель, Node-загрузчик пишет строки в ClickHouse, Python считает
дайджест по сырому архиву, а отчёт по диапазону собирается отдельным заданием
в CSV. Три рантайма (Node, Go, Python), пять внешних систем и четыре фоновых
задания. Очередь носит только ссылки на объекты: тело пачки всегда в S3.

## Компоненты

| Компонент | Роль | Provider |
|-----------|------|----------|
| Lake (Node) | HTTP-дверь: ключи тенантов, дедуп, сырой архив, батчи, обзор, отчёты; консьюмеры `load`, `buildReport`, `finalizeDigest` | postgres, redis (kv + queue), clickhouse, s3, mailpit, local (ids) |
| Normalizer (Go) | Консьюмер `events_raw`: читает сырой NDJSON из S3, отбрасывает битые строки, выводит source/path/isBot, пишет `clean/<batch>.ndjson` и публикует указатель | s3, redis (queue) |
| Digest (Python) | Консьюмер `batch_loaded`: читает сырой архив, считает уникальных акторов, долю ботов и топ-событие, пишет `digest/<tenant>/<batch>.json` | s3, redis (queue + kv) |
| Postgres | `Tenant`, `EventBatch`, `Report`, `Digest`, outbox | `sql` |
| Redis | дедуп `seen:<tenant>:<eventId>` с TTL 24ч; очереди `events_raw`, `batch_clean`, `batch_loaded`, `report_requested`, `digest_ready`; счётчик `lake:digests` | `kv`, `queue` |
| ClickHouse | таблица `Event` (`DateTime64`, TTL 90 дней), только append | `olap` |
| MinIO/S3 | `raw/<tenant>/<day>/<batch>.ndjson`, `clean/<batch>.ndjson`, `digest/<tenant>/<batch>.json`, `reports/<id>.csv` | `blob` |
| Mailpit | письмо «Report ready» владельцу тенанта | `mail` |

Внешних систем пять: Postgres, Redis, ClickHouse, MinIO и Mailpit. Фоновых
заданий пять: Go `normalize`, Node `load`, `buildReport`, `finalizeDigest`
и Python `digest`. Три рантайма и три консьюмера.

```
 SDK ──POST /v1/collect──▶ Lake (Node) ── raw NDJSON ──▶ S3 raw/…
                              │  dedupe (Redis, 24h)          │
                              └── events_raw ──▶ Redis ──▶ Normalizer (Go)
                                                              │ reads raw, writes clean/
                                                              ▼
                                                        S3 clean/…
                                                              │
                              Lake.load ◀── batch_clean ──────┘
                                 │
                                 ├── ClickHouse Event (append)
                                 └── batch_loaded ──▶ Digest (Python)
                                                         │ reads raw/, writes digest/
                                                         ▼
                              Lake.finalizeDigest ◀── digest_ready
                                 │
                                 └── Digest row + Tenant.digestKey

 POST /v1/reports ──▶ Report(queued) ── report_requested ──▶ Lake.buildReport
                                                              │ olapSelect
                                                              ├── reports/<id>.csv ──▶ S3
                                                              └── mail ──▶ Mailpit
```

## Модель

- `createTenant` заводит тенанта и ключ `ak_…`; в демо это открытая
  операция, в реальном контуре её закрывает IAM. `Tenant.apiKey` уникален.
- `collect` принимает до 200 событий. Каждый `eventId` занимается в Redis
  ключом `seen:<tenant>:<eventId>` с TTL 24 часа (kv объявлен как
  `ttl: 86400s`), поэтому повтор в пределах суток — `duplicates`, а не
  новая строка. Дубликаты внутри одной пачки тоже считаются.
- Принятые события пишутся одним NDJSON-объектом в
  `raw/<tenant>/<day>/<batch>.ndjson`; `EventBatch` получает `received`,
  `accepted`, `duplicates`, `rejected` и фазу `received`. В очередь уходит
  только `{batchId, tenantId, rawKey}`.
- Go `normalize` читает объект, приводит имя к нижнему регистру, проверяет
  `occurredAt` (`RFC3339`), выводит `source` из хоста URL (без `www.`),
  `path` без query, `isBot` по user-agent (bot/crawler/spider/headless/
  curl/wget). Строка без id, имени или времени — `rejected`; она не
  попадает в чистую пачку. Результат — `clean/<batch>.ndjson` и сообщение
  `batch_clean` с `accepted`/`rejected`.
- Node `load` читает чистую пачку, добавляет по строке в ClickHouse
  (`olapAppend`), переводит батч в `loaded` и публикует `batch_loaded`.
  Идентификатор строки — `<tenant>:<batch>:<eventId>`; повтор задания
  допишет те же строки, но отчёт считает `DISTINCT actorId`, поэтому
  дубль не увеличивает число людей.
- Python `digest` читает **сырой** архив (не ClickHouse), сам выводит
  бота из user-agent (как Go — по тем же маркерам), считает события,
  уникальных акторов и топ-событие, пишет объект и публикует
  `digest_ready`. Node `finalizeDigest` вставляет строку `Digest` и
  обновляет `Tenant.digestKey`.
- `requestReport` только записывает `Report(queued)` и публикует задание.
  `buildReport` делает два типизированных `olapSelect`: итоги по тенанту
  за диапазон (с `count(DISTINCT actorId)`) и разбивку по имени события,
  пишет CSV в S3, переводит отчёт в `done` и шлёт письмо.
- `overview` читает те же агрегаты без диапазона; `report` отдаёт
  сохранённую строку и заново читает разбивку, чтобы «готовый» отчёт и
  живой запрос не расходились.

## API

| Метод | Путь | Успех | Ошибки |
|-------|------|-------|--------|
| POST | `/v1/tenants` | 201 | 400 Invalid, 409 Conflict |
| POST | `/v1/collect` | 202 | 400 Invalid, 404 NotFound, 503 Unavailable |
| GET | `/v1/batches/:batchId` | 200 | 404 |
| GET | `/v1/overview/:tenantId` | 200 | 404, 503 |
| POST | `/v1/reports` | 202 | 400, 404 |
| GET | `/v1/reports/:reportId` | 200 | 404, 503 |
| GET | `/v1/digests/:tenantId` | 200 | — |
| GET | `/v1/ping` (Normalizer, Digest) | 200 | — |

Очереди: `events_raw` (Lake → Go), `batch_clean` (Go → Node),
`batch_loaded` (Node → Python), `digest_ready` (Python → Node),
`report_requested` (Lake → Lake).

## Запуск

```bash
arcod check                  # 0 ошибок, W012 на пробы
arcod build --impl --port 8098
./smoke.sh                   # compose + сценарий, PASS
```

Порты: Lake 8098, Normalizer 8099, Digest 8100. Остановка:
`arcod run --down --impl` или
`docker compose -f .arcod/build/docker-compose.yml down -v`.

Smoke проверяет: тенанта и ключ, пачку из 6 событий (4 приняты, 1 дубликат,
1 битое), повтор `eventId` во второй пачке (0 принятых, 1 дубликат), фазу
`loaded` и `clean/<batch>.ndjson`, обзор из ClickHouse (4 события,
3 актора, 1 бот, топ-3), отчёт-задание с CSV и письмом, Python-дайджест
(4/3/1, топ `page_view`), 400 на пустую пачку и перевёрнутый диапазон,
404 на неизвестный ключ/батч/тенанта/отчёт.

## Опыт использования Arc

**Что хорошо легло.**

- Указатель вместо тела в очереди: `queuePublish` с `{batchId, rawKey}`
  в Node и `io.QueuePublish` в Go дают один конверт; Go читает объект через
  `BlobGetBytes`, Python — через `blobGet`. Один S3-ключ понимают все три
  рантайма (#93 закрыт).
- `list<EventInput>` как параметр HTTP-операции: 200 событий в одном теле
  разбираются в список записей, дефолт `value: number = 0` работает.
- `olap` в Node: `olapAppend` пишет строку, `olapSelect` с
  `where: { occurredAt: { gte, lt } }`, `groupBy` и
  `count(DISTINCT actorId)` отдаёт готовые агрегаты. Диапазон дат и
  уникальные акторы считает ClickHouse, а не тело.
- Python-консьюмер с `blob + queue + kv`: `io.blobGet`, `io.publish`,
  `io.counter` и `json` из stdlib работают; отдельный SQL Python-сервису не
  нужен.
- Go-консьюмер с `blob + queue`: `BlobGetBytes`/`BlobPut` и
  `QueuePublish` из задания работают, JSON-разбор и `time.RFC3339` — свои.
- `error Conflict` на уникальном `Tenant.apiKey`: повтор ключа — 409, а не
  500.

**Чего не хватило.**

- **#108 — дедуп не атомарный.** В рантайме есть `claim` (`SET NX`), но
  тело его не видит: приходится делать `has` + `set`. При нескольких
  репликах шлюза два одновременных запроса с одним `eventId` оба пройдут
  проверку. Нужен `kv.claim(key, ttl)` в capability.
- **TTL счётчика не задаётся.** `io.counter` — это `INCRBY`, TTL у нового
  ключа не появляется, поэтому счётчик нельзя использовать как маркер дедупа:
  ключи `seen:*` пришлось бы чистить вручную. TTL живёт только у `set`.
  Это наблюдение, отдельного issue нет: `counter` задуман как счётчик, а не
  как запись.
- **#96 — OLAP есть только у Node.** Go-нормализатор и Python-дайджест не
  могут ни писать в ClickHouse, ни читать его: оба работают через S3. Для
  «аналитического озера» это заметное ограничение — нормализатор мог бы
  писать батч сам.
- **#109 — нет `olap.appendMany`.** 200 событий — это 200 HTTP-запросов к
  ClickHouse по одному. Для пачки нужен один `INSERT … FORMAT JSONEachRow`
  со списком строк.
- **Параметры задания не типизированы в рантайме.** `at`/`fromAt` в
  job-сообщении объявлены `string`: значение приходит из JSON очереди, а не
  через HTTP-разбор, и `check` не подсказывает, что `datetime` в задании —
  только обещание модели. Мы парсим строку в теле.

Наблюдения без issue:

- Отчёт читает разбивку заново при каждом `GET /v1/reports/:id`; при
  холодном ClickHouse это два запроса на чтение. Кэш отчёта — следующий шаг.
- `buildReport` шлёт письмо на каждый успешный запуск; повтор задания после
  падения отправит второе письмо. Идемпотентность доставки — забота
  `mail.send`, а не задания.
- Сырой архив не чистится: `raw/` растёт вечно, TTL 90 дней есть только у
  ClickHouse. Для продакшена нужен lifecycle-полиси на бакете (в компоузе
  MinIO-мок его не проверяет).

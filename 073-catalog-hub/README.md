# 073 — Catalog Hub

Мультитенантный каталог товаров: продавцы заводят товары и варианты (SKU),
публикуют их в витрину, загружают изображения, получают остатки из ERP
поставщика и аудит маржи. Три рантайма (Node, Go, Python), девять провайдеров
и шесть внешних систем. Postgres — система записи (единственный писатель —
Node), Redis держит кэш витрины, очередь и счётчики, MinIO — изображения,
манифесты и отчёты, Keycloak — личности продавцов, Mailpit — письма о низком
остатке и марже, ERP-мок — живой источник остатков и закупочной цены.

## Компоненты

| Компонент | Роль | Provider |
|-----------|------|----------|
| Api (Node) | HTTP-дверь и единственный писатель SQL: товары, варианты, медиа, аудит, кэш витрины, счётчики просмотров; вызов ERP | postgres, redis (kv + queue), s3, mailpit, keycloak, local (ids), endpoint (ERP) |
| MediaWorker (Go) | Консьюмер `media_uploaded`: читает байты из S3, проверяет PNG/JPEG по заголовку, считает SHA-256 и пишет манифест `derived/<id>.json` | s3, redis (queue), local (hash) |
| PriceAudit (Python) | Консьюмер `product_published`: читает снимок каталога из S3, считает маржу, пишет отчёт `audit/<product>.json` и публикует `audit_ready` | s3, redis (queue + kv) |
| Postgres | `Product`, `Variant`, `Media`, `Audit` | `sql` |
| Redis | очереди `media_uploaded`, `media_ready`, `product_published`, `audit_ready`; кэш `catalog:storefront:*`, счётчики `catalog:views:*`, `catalog:audits` | `kv`, `queue` |
| MinIO | изображения `media/<product>/<id>.<ext>`, снимки `catalog/<product>.json`, манифесты `derived/<media>.json`, отчёты `audit/<product>.json` | `blob` |
| Keycloak | продавцы ann/ben (роль `vendor`), ops (`admin`), клиент `arcod-web` | `identity` |
| Mailpit | письмо о низком остатке, письмо об отклонённой марже | `mail` |
| ERP mock | `POST /erp/stock` по SKU: остаток и закупочная цена | `endpoint` |

Внешних систем шесть: Postgres, Redis, MinIO, Keycloak, Mailpit и ERP-мок.
Фоновых заданий четыре: Go `scan`, Python `audit`, Node `finalizeMedia`
и `finalizeAudit` (последние два — тоже задания очереди).

```
 ann ──▶ Api (Node) ── sql ──▶ Postgres
          │  │  │  │
          │  │  │  └── kv ───▶ Redis (кэш витрины, счётчики)
          │  │  └───── blob ─▶ MinIO (media, catalog snapshot)
          │  └──────── queue ─▶ Redis ──▶ MediaWorker (Go) ──▶ derived/<id>.json
          │                         │
          │                         └──▶ PriceAudit (Python) ──▶ audit/<id>.json
          │                                   │
          │                                   └── audit_ready ──▶ finalizeAudit (Node)
          └──────── endpoint ─▶ ERP mock (stock, cost)
```

## Модель

- Товар рождается в `draft`; владелец — `io.actor().id`, его адрес —
  `io.actor().email`. `Product.slug` уникален, `Variant.sku` уникален
  глобально.
- `createProduct` — `auth transactional op`: строка товара и все варианты
  коммитятся вместе. Дубликат SKU в списке возвращает объявленную
  `SkuTaken` (409) и откатывает товар целиком; в smoke после отказа
  `GET /v1/storefront/rollback-tee` отвечает 404, `/v1/stats` — 0 товаров.
- `addVariant` тоже транзакционный: строка и `variantCount` меняются вместе;
  чужой продавец получает 403, дубликат SKU — `SkuTaken`.
- `publish` собирает снимок товара и вариантов, пишет его в S3
  (`files.put`), переводит товар в `published`, инвалидирует кэш витрины и
  публикует `product_published`. Повторная публикация — 409.
- `uploadMedia` принимает base64, декодирует в байты и пишет
  `blobPutBytes` (не JSON-обёртку). Строка `Media` рождается `uploaded`,
  счётчик медиа товара двигается, в очередь уходит `media_uploaded`.
- Go `scan` читает объект, проверяет сигнатуру PNG/JPEG, достаёт ширину и
  высоту из IHDR/SOF (без image-библиотеки), считает SHA-256, пишет манифест
  и публикует `media_ready`. Node-задание ставит `ready` или `rejected`;
  текст, присланный как `image/png`, получает `rejected` и не ретраится.
- Python `audit` читает `catalog/<product>.json` из S3, считает маржу по
  сумме цен и закупочных цен вариантов, пишет `audit/<product>.json`,
  двигает `catalog:audits` и публикует `audit_ready`. Node-задание
  сохраняет `Audit`, флаг на товаре и, если маржа ниже 1500 bps, шлёт письмо.
- `storefront` читает Redis (`catalog:storefront:<slug>`), при промахе —
  SQL и кладёт строку в кэш на 300 секунд. `syncStock` и `publish`
  инвалидируют ключ, поэтому после синхронизации витрина показывает новые
  остатки, а не пятиминутный кэш.
- `productView` — один `io.counter` по сырому ключу
  `catalog:views:<product>`; `Product` при просмотре не пишется.
- `syncStock` спрашивает ERP по каждому SKU, обновляет `stock` и
  `costCents`, считает варианты ниже 5 единиц, пишет `lowStockCount` и шлёт
  одно письмо продавцу.

## API

| Метод | Путь | Успех | Ошибки |
|-------|------|-------|--------|
| GET | `/v1/ping` | 200 | — |
| POST | `/v1/products` | 201 | 400 Invalid, 401 Unauthorized, 403 Forbidden, 409 Conflict/SkuTaken |
| POST | `/v1/products/:productId/variants` | 201 | 400, 401, 403, 404, 409 SkuTaken |
| POST | `/v1/products/:productId/publish` | 202 | 400, 401, 403, 404, 409 |
| POST | `/v1/products/:productId/media` | 201 | 400, 401, 403, 404, 503 Unavailable |
| POST | `/v1/products/:productId/stock` | 200 | 401, 403, 404, 503 |
| GET | `/v1/storefront/:slug` | 200 | 404 |
| POST | `/v1/products/:productId/view` | 200 | 404 |
| GET | `/v1/products/:productId/media` | 200 | — |
| GET | `/v1/audit/:productId` | 200 | 404 |
| GET | `/v1/stats` | 200 | — |
| GET | `/v1/ping` (MediaWorker, PriceAudit) | 200 | — |

Очереди: `media_uploaded`, `product_published` (Node → Go/Python),
`media_ready`, `audit_ready` (Go/Python → Node).

## Запуск

```bash
arcod check                  # 0 ошибок, W012 на пробы
arcod build --impl --port 8095
./smoke.sh                   # ERP-мок + compose + сценарий, PASS
```

Порты: Api 8095, MediaWorker 8096, PriceAudit 8097, ERP-мок 8094 (его
поднимает `smoke.sh`). Остановка:
`arcod run --down --impl` или
`docker compose -f .arcod/build/docker-compose.yml down -v`.

Smoke проверяет: анонимный 401, транзакционный откат по дубликату SKU,
создание товара с двумя вариантами, чужой 403, дубликаты slug и SKU, publish
202, отчёт Python с маржой 800 bps и флагом, загрузку PNG и его разбор Go
(1×1, SHA-256), отказ текстовому «изображению», витрину из SQL и затем из
Redis, счётчик просмотров 1→2, синхронизацию остатков 3/12 с низким остатком,
два письма в Mailpit, статистику 1/2/2/1/1, 404 и повторный 409.

## Опыт использования Arc

**Что хорошо легло.**

- `transactional op` (#98) — ровно то, чего не хватало каталогу: товар и его
  варианты коммитятся вместе, а пойманный дубликат SKU, возвращённый как
  `SkuTaken`, откатывает уже вставленную строку. Проверено на живом Postgres:
  после 409 `/v1/stats` — 0 товаров. Это же покрывает `addVariant` с его
  `variantCount`.
- `error SkuTaken status 409` (#104) — доменная ошибка наконец имеет свой
  HTTP-код; `check` не жалуется, OpenAPI/GraphQL получают тот же статус.
- `io.counter` в Node-сервисе с `sql + kv` (#103) — просмотры считаются
  одним `INCRBY` по сырому ключу, без read-modify-write и без строки в SQL.
- Мультиязычный blob: Node пишет `blobPutBytes`, Go читает тот же объект
  `BlobGetBytes` и пишет манифест; Python читает снимок Node через
  `blobGet` и пишет отчёт через `blobPut`. Префиксов `objects/` больше нет
  (#93), Python-кит видит blob (#88).
- Python-консьюмер публикует через `io.publish` — тот же конверт, что
  `queuePublish` у Node/Go (#95); сообщение не ушло в dead letter.
- `list<VariantInput>` как параметр операции разбирается из JSON и
  разворачивается в список записей; `io.actor().email` отдаёт адрес из
  токена, тело запроса его не подменяет.
- `endpoint`: `io.remote('ErpApi', 'stock', …)` из контейнера попадает на
  `localhost:8094` хоста через `host.docker.internal`, 4xx внешнего сервиса
  приходит как `{status, body}`, а не исключением (#86).

**Чего не хватило.**

- **#106** — порядок проверок у `auth op`: анонимный `POST /v1/products` с
  пустым телом получает 400 `missing parameter title`, а не 401. С полным
  телом тот же запрос — 401. Аноним видит имена параметров, а ответ зависит
  от формы тела; проверка личности должна идти первой.
- **#107** — `A126` не видит записи, разрешённые в `effects { allow
  store.insert, store.update }` сервиса: `transactional op` с `io.insert`
  в теле всё равно получает warning «declares no write to store». Warning
  исчезает, только если продублировать `effects: store.insert` на операции.
- **Наблюдение без issue.** Настоящего ресайза изображений нет: Go-воркер
  проверяет формат, размеры и хеш, но не строит превью. Для превью нужна
  image-библиотека, а тело Go не может добавить `import`; это ограничение
  примера, а не языка.
- **Наблюдение без issue.** `syncStock` обновляет варианты по одному: явной
  транзакции на несколько строк нет (#98 закрывает только один op, но
  внешний вызов внутри транзакции всё равно был бы плохой идеей). При падении
  посередине остатки будут частично новыми; витрина инвалидируется только в
  конце.
- **Наблюдение без issue.** Кэш витрины — один ключ на slug и ручная
  инвалидация в двух операциях. При нескольких репликах и записи в обход
  сервиса ключ придётся чистить отдельно.

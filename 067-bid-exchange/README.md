# 067 — Bid Exchange

Биржа рекламы в реальном времени: SSP присылает заявку на показ, биржа
торгует плейсмент между собственными кампаниями и тремя внешними DSP,
списывает вторую цену, ведёт пейсинг бюджета в Redis и раз в день выставляет
счёт. Три рантайма (Node, Go, Python), три фоновых консьюмера и шесть внешних
систем.

Аукцион устроен как в RTB: побеждает максимальная ставка, платит
`max(вторая ставка, floor)`, но не больше своей ставки. Свои кампании биржа
держит в Postgres, креативы — в S3; DSP отвечают по HTTP и приносят разметку
в ответе. Пейсинг — отдельный Go-консьюмер: он считает потраченное в сырых
Redis-ключах и, когда дневной бюджет кампании исчерпан, публикует
`budget_exhausted`; Node по этому сообщению ставит кампанию на паузу.

## Компоненты

| Компонент | Роль | Provider |
|-----------|------|----------|
| Exchange (Node) | HTTP-дверь: кампании и креативы, аукцион, клики, статистика, закрытие дня, счета; консьюмеры `persistInvoice`, `deliverInvoice`, `pauseCampaign` | postgres, redis (kv + queue), minio, clickhouse, keycloak, mailpit, 3 × DSP endpoint |
| Pacer (Go) | Консьюмер `bid_won`: два сырых счётчика Redis на кампанию, проверка дневного бюджета, публикация `budget_exhausted` | redis (kv + queue) |
| Billing (Python) | Консьюмер `day_close`: читает снимок дня из S3, группирует по рекламодателю и кампании, пишет CSV, публикует `invoice_computed` | minio, redis (queue), local (ids) |
| Postgres | `Campaign`, `Auction`, `Invoice`, `InvoiceLine`, outbox | `sql` |
| Redis | частотный кап `cap:<campaign>:<user>:<day>` (TTL 24ч), ключи пейсинга `pace:spend:*` / `pace:wins:*`, очереди `bid_won`, `budget_exhausted`, `day_close`, `invoice_computed`, `invoice_issued` | `kv`, `queue` |
| ClickHouse | таблица `Delivery` (показы и клики, TTL 90 дней) | `olap` |
| MinIO/S3 | `creatives/<campaign>.html`, `days/<day>/auctions.ndjson`, `invoices/<day>/<advertiser>.csv` | `blob` |
| Keycloak | роли `advertiser` и `admin`; рекламодатель приходит из токена | `identity` |
| Mailpit | письмо «Budget exhausted» и письмо со счётом | `mail` |
| DSP mock | три внешних сервиса `DspNorth`, `DspSouth`, `DspHouse` на одном хосте | `endpoint` |

Внешних систем шесть: Postgres, Redis, ClickHouse, MinIO, Keycloak, Mailpit;
плюс три DSP за одним моком. Фоновых консьюмеров три: Go `pace`,
Python `billDay`, Node `persistInvoice` (и два коротких — `deliverInvoice`,
`pauseCampaign`).

```
 SSP ──POST /v1/auctions──▶ Exchange (Node)
                              │  Campaign из Postgres + cap из Redis
                              ├── DspNorth / DspSouth / DspHouse (HTTP)
                              ├── вторая цена, Auction + spent
                              ├── Delivery ──▶ ClickHouse
                              └── bid_won ──▶ Redis ──▶ Pacer (Go)
                                                          │ INCR pace:spend
                                                          │ INCR pace:wins
                                                          └ budget_exhausted
                                                              │
                              pauseCampaign ◀─────────────────┘
                              │ state = paused + письмо

 POST /v1/billing/days ─▶ closeDay: days/<day>/auctions.ndjson в S3
                              └ day_close ──▶ Billing (Python)
                                                │ CSV в S3
                                                └ invoice_computed
                                                    │
                              persistInvoice ◀──────┘ Invoice + InvoiceLine
                              └ invoice_issued ──▶ deliverInvoice ──▶ Mailpit
```

## Модель

- `Campaign` — ставка в центах за показ, дневной бюджет, страна, категория,
  креатив в S3, счётчики `spentCents/impressions/clicks` и `state`.
  Рекламодатель — `sub` и email из токена, телу не верят.
- `auction` — публичная операция. Кандидаты: активные кампании нужной страны,
  у которых `spentCents < dailyBudgetCents` и нет ключа
  `cap:<campaign>:<user>:<day>`; из них берётся кампания с максимальной
  ставкой. Параллельно опрашиваются три DSP; ответ ниже floor игнорируется,
  недоступная DSP не роняет аукцион. Победитель получает показ, платит
  `min(своя ставка, max(вторая ставка, floor))`.
- Показ своей кампании — один факт: `spentCents += цена`,
  `impressions += 1`, строка `Auction`, строка `Delivery` в ClickHouse,
  сообщение `bid_won` и ключ частотного капа. Показ DSP в SQL и ClickHouse не
  попадает: это ответ, а не биллингуемый факт.
- `click` — условный `updateWhere({id, clicked:false})`; повторный beacon
  отвечает 200, но второй клик не считается. Клик — отдельная строка
  `Delivery` с `priceCents: 0`.
- `campaignStats` — бюджет из SQL, показы/клики/уникальные пользователи из
  ClickHouse (`olapSelect` с `count(DISTINCT userId)`), CTR считается из двух
  счётчиков.
- `closeDay` (только admin) пишет NDJSON со всеми выигранными аукционами дня в
  S3 и публикует `day_close`. Повтор отклоняется, если счёт за этот день уже
  есть.
- Python `billDay` читает снимок, группирует по `(advertiserId, campaignId)`,
  пишет CSV `invoices/<day>/<advertiser>.csv` и публикует `invoice_computed`
  со строками счёта. Node `persistInvoice` вставляет `Invoice` и
  `InvoiceLine` (повтор отсекается поиском по `advertiserId + day`), затем
  `invoice_issued`; `deliverInvoice` шлёт письмо и переводит счёт в
  `delivered`.
- `pauseCampaign` — замыкание пейсинга: Go увидел `spent >= budget` в Redis и
  опубликовал `budget_exhausted`, Node поставил `state: paused` и отправил
  письмо. Следующий аукцион кампанию уже не видит.

## API

| Метод | Путь | Успех | Ошибки |
|-------|------|-------|--------|
| POST | `/v1/campaigns` | 201 | 400 Invalid, 401 Unauthorized |
| POST | `/v1/auctions` | 200 | 400 Invalid |
| POST | `/v1/clicks/:auctionId` | 200 | 400 Invalid, 404 NotFound |
| GET | `/v1/campaigns` | 200 | 401 |
| GET | `/v1/campaigns/:campaignId/stats` | 200 | 401, 403 Forbidden, 404 |
| POST | `/v1/billing/days` | 202 | 400, 401, 403, 409 Conflict |
| GET | `/v1/invoices` | 200 | 401 |
| GET | `/v1/invoices/:invoiceId` | 200 | 401, 403, 404 |
| GET | `/v1/ping` (Pacer, Billing) | 200 | — |

Очереди: `bid_won` (Node → Go), `budget_exhausted` (Go → Node),
`day_close` (Node → Python), `invoice_computed` (Python → Node),
`invoice_issued` (Node → Node).

## Запуск

```bash
arcod check                  # 0 ошибок, W012 на операции без примеров, W048 на DSP
arcod build --impl --port 8096
arcod run --impl --port 8096 # или ./smoke.sh: build + compose + сценарий
./smoke.sh                   # PASS
```

Порты: Exchange 8096, Pacer 8097, Billing 8098; DSP-мок слушает 8095 на хосте.
Остановка: `arcod run --down --impl` или
`docker compose -f .arcod/build/docker-compose.yml down -v`.

Smoke проверяет: анонимный `POST /v1/campaigns` → 401; две кампании; аукцион,
где своя кампания выигрывает по второй цене 160 (DSP ставил 160, house — 100);
повтор тому же пользователю уходит в DSP из-за частотного капа; третий аукцион
доводит `pace:spend` до 320 при бюджете 300 — Go публикует
`budget_exhausted`, кампания становится `paused`; четвёртый аукцион её не
видит; US-аукцион выигрывает вторая кампания за 130; клик и повторный клик —
один клик; статистика 2/1/320/2 с CTR 0.5; `closeDay` только для admin;
Python считает счёт на 450 центов (3 показа, 2 клика, 2 строки), CSV в S3;
письма «Budget exhausted» и «Invoice»; повторное закрытие дня → 409; 400, 404,
401.

## Опыт использования Arc

Что сработало:

- три рантайма в одном модуле и общий контракт: Go- и Python-консьюмеры
  читают те же сообщения, что публикует Node; `io.remote` к трём `external service` с разными `endpoint(url)`;
- `auth op` + роли Keycloak: рекламодатель берётся из токена, чужой счёт и
  чужая статистика — 403, аноним — 401;
- `updateWhere` с `inc` и с предусловием `clicked: false` — идемпотентный клик
  без отдельной блокировки;
- `olapSelect` с `count(DISTINCT userId)` и `groupBy kind` — статистика без
  вычитки строк в память;
- Go `KV.Incr` пишет сырой ключ, и это видно из `redis-cli GET pace:spend:*`;
  значение совпало с `Campaign.spentCents` (320);
- Python читает объект S3 и публикует сообщение — межъязыковой обмен работает
  без SQL.

Чего не хватило и как обошли:

- **Два SQL-сервиса в одной базе не стартуют (#110).** Python-кит кладёт в
  `MIGRATIONS` таблицы для всех типов модуля, включая DTO (`AuctionResult`,
  `BidRequest`), а эмитированный `migrations-service-<name>/changelog.json` —
  только сущности. Общий `arcod_migrations` хранит версию → checksum, поэтому
  второй сервис падает с `migration 0003 (auctionresult) was edited after it
  was applied` (или получает 500 на каждом SQL-запросе). В примере схемой
  владеет только Node: `Billing` не объявляет `store: sql`, читает снимок дня
  из S3, а строки счёта пишет Node-джоб `persistInvoice`. Как только #110
  закрыт, `billDay` можно вернуть на SQL и писать `Invoice`/`InvoiceLine`
  прямо из Python.
- **W048 — ложное срабатывание (#111).** `auction` вызывает три DSP внутри
  `try/catch` и продолжает аукцион без недоступной стороны, но `check` всё
  равно пишет «calls DspNorth.bid … and declares no error», хотя подсказка
  предлагает именно «catch the failure in the body».
- **Частотный кап неатомарен (#108).** `has` + `set` — два вызова; при
  нескольких репликах Exchange два параллельных аукциона одного пользователя
  могут оба пройти кап. Для демо хватает, для продакшена нужен `SET NX`
  (в рантайме он есть, в capability — нет).

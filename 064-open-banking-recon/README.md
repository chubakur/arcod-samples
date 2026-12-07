# 064 — Open-banking reconciliation

Система сверки банковских операций для казначейства. Банк присылает вебхуки,
Go-скринер ловит дубликаты и всплески в Redis, Python-нормализатор приводит
ссылку к канону и считает комиссию, Node-край сопоставляет операции с
ожидаемыми платежами в Postgres, добирает детали у банка, пишет исключения в
CSV в S3 и отправляет дайджест письмом.

Это не «сервис + kv»: три рантайма, три темы очереди, шесть внешних систем,
два фоновых консьюмера на разных языках и синхронный внешний вызов банка.

## Компоненты

```
                 ┌──────────────────────────────┐
 bank webhook ──▶│ Api (Node)                   │──▶ Postgres: Account,
                 │  row + raw JSON + publish    │      Payment, BankTx,
                 │                              │      ReconRun, Exception
                 └──────────┬───────────────────┘──▶ S3: raw/<acct>/<ext>.json
                            │ arcod:q:raw
                            ▼
                 ┌──────────────────────────────┐
                 │ Screener (Go)                │──▶ Redis kv: seen:<acct>:<ref>,
                 │  dedup + velocity            │      velocity:<acct>:<minute>
                 └──────────┬───────────────────┘
                            │ arcod:q:normalize
                            ▼
                 ┌──────────────────────────────┐
                 │ Normalizer (Python)          │──▶ Redis kv (счётчики)
                 │  canonical ref + fee + ccy   │
                 └──────────┬───────────────────┘
                            │ arcod:q:normalized
                            ▼
                 ┌──────────────────────────────┐
                 │ Api.applyNormalized (Node)   │──▶ Postgres: BankTx
                 └──────────────────────────────┘

 POST /reconcile ──▶ arcod:q:reconcile ──▶ Api.reconcile (Node)
      ├─ exact match: normalizedRef == Payment.reference, amount, currency
      ├─ exceptions: duplicate / amount / currency / no expected payment
      ├─ BankApi.detail (external HTTP) for leftovers
      ├─ S3: reports/<runId>.csv
      └─ Mailpit: digest to the account owner
```

## Компонент → provider

| Компонент | Роль | Provider |
|-----------|------|----------|
| Api (Node) | HTTP, SQL, S3, письма, IAM, банк | postgres, redis (queue + kv), s3, keycloak, mailpit, endpoint (BankApi) |
| Screener (Go) | дедуп ссылок, velocity, публикация | redis kv, redis queue |
| Normalizer (Python) | канонизация ссылки, комиссия, валюта | redis kv, redis queue |
| Postgres | счета, платежи, транзакции, прогоны, исключения | `db` |
| Redis | очередь `raw/normalize/normalized/reconcile` и kv | `queue` |
| MinIO/S3 | сырые вебхуки и CSV-отчёты | `s3` |
| Keycloak | логины ann/ben/ops, роли `admin` | `idp` |
| Mailpit | дайджест сверки | `mailpit` |
| BankApi mock | детали операции для исключений | `mock-bank.mjs` на хосте |

Внешних систем шесть: Postgres, Redis, S3, Keycloak, Mailpit и HTTP-API банка.

## API

| Метод | Путь | Auth | Что делает |
|-------|------|------|------------|
| POST | `/v1/accounts` | да | счёт по IBAN, владелец из токена |
| POST | `/v1/accounts/:accountId/payments` | да | ожидаемый платёж (reference уникален) |
| POST | `/v1/bank/:accountId/tx` | нет | вебхук банка, `externalId` идемпотентен |
| GET | `/v1/accounts/:accountId/transactions` | да | состояние конвейера |
| POST | `/v1/accounts/:accountId/reconcile` | да | запуск сверки за период |
| GET | `/v1/runs/:runId` | да | счётчики прогона |
| GET | `/v1/runs/:runId/report` | да | CSV из S3, `text/csv` |

Вебхук публичный: у банка нет токена Keycloak. Изоляция — по `ownerId` из
токена; чужой счёт отвечает 403, анонимный запрос — 401.

## Запуск

```bash
# из каталога примера
node /tmp/arcod-verify/bin/arcod.mjs check
node mock-bank.mjs &                 # порт 9099, его вызывает BankApi
ARCOD_JS=/tmp/arcod-verify/bin/arcod.mjs ./smoke.sh
```

`smoke.sh` сам делает `check`, `build --impl --port 8131`, поднимает
docker-compose, ждёт три сервиса, прогоняет сценарий и заканчивается `PASS`.
Остановка: `docker compose -f .arcod/build/docker-compose.yml down -v`.

Порты: Api 8131, Screener 8132, Normalizer 8133, mock банка 9099.

## Сценарий smoke

1. Анонимный `POST /v1/accounts` → 401, создание счёта → 201, повтор IBAN → 409.
2. Три ожидаемых платежа, повтор reference → 409.
3. Пять вебхуков: ` inv/1001 `, `INV-1001`, `1002`, `1003` в USD, `9999`.
   Повтор `TX1` возвращает ту же строку, неизвестный счёт → 404.
4. Конвейер: Go помечает `INV-1001` как `duplicate_reference` (risk 60),
   Python сводит ссылки к `1001/1002/1003/9999`, ставит `currency_mismatch`
   для USD и комиссию 50 центов (0.5%, минимум 50).
5. Сверка: 2 совпадения (20000 центов), 3 исключения; банк отдаёт narrative
   и risk 82 для `9999`.
6. CSV из S3: заголовок и три строки с причинами; чужой пользователь → 403.
7. Mailpit: дайджест «Reconciliation 2026-12» с `exceptions: 3`.

## Опыт использования Arc

**Что получилось хорошо.**

- Три рантайма в одном модуле работают: Go-консьюмер и Python-джоб стоят в
  одной цепочке тем, Node-край владеет SQL/S3/почтой. `check` — 0 ошибок,
  только W012 (нет примеров) и W015 (неиспользованный `Unauthorized`).
- Очередь межъязыковая: Go публикует `normalize`, Python читает и публикует
  `normalized`, Node-консьюмер обновляет строку. Формат конверта
  `{payload, attempts}` один для всех.
- `io.counter` и `io.set` теперь один провод: Node `io.set('limit:x','100000')`
  читается Go `io.KV.Get`, а Go `io.KV.Incr('usage:x',1)` и Node
  `io.counter('usage:x',1)` двигают один счётчик (проверено на `30d128e`, #87).
- `io.remote` на 4xx с JSON-телом возвращает `{status, body}`: 404 банка
  разобран как ответ, а не исключение (#86, проверено на `30d128e`).
- `file: "text/csv"` + `blobGetBytes` отдают байты с правильным content-type
  (#53/#81 закрыты, используется).
- Идемпотентность вебхука и уникальный reference дают честные 200/409 без
  предварительного скана.

**Чего не хватило.**

- **Python-кит без blob (#88).** Нормализатор не может прочитать выписку из
  S3, поэтому строки идут через Redis. Для потока транзакций это нормально,
  для «S3-CSV → Python-парсер» — лишний узел. `check` отказывает заранее:
  `A115 ... does not carry uses files: blob`.
- **Go-кит: entity-SQL нет (#117), blob — #76.** Скринер не может сверить
  валюту счёта с Postgres через `io.find`; доступен только kv-фасад и
  `PG.Query`. Сырой JSON архивирует Node.
- **Нет общего impl-модуля (#39).** `canonicalRef` продублирован в Go и Python:
  правила обязаны совпадать, иначе дедуп разойдётся с нормализацией. A093
  ловит только одинаковые top-level имена (три `CCY` поймал), но не
  семантическое дублирование.
- **Асинхронный прогон не имеет события завершения.** `GET /v1/runs/:runId`
  приходится опрашивать; отдельного вебхука/стрима «reconcile done» нет.
  В smoke — polling с таймаутом.
- Поле `status` не используется: запись с `status: "done"` считалась бы
  исходом HTTP-операции (#84), поэтому везде `phase`.

## Ограничения модели

- Ссылка платежа уникальна глобально, а не в рамках счёта: композитный
  `unique` не понадобился, зато два счёта не могут иметь reference `1001`.
- Ставка комиссии и порог velocity (20/мин) — константы в телах, не тарифы.
- Сверка идёт по точному совпадению reference + суммы + валюты. Частичные
  платежи, курсовые разницы и ручной матчинг не реализованы.
- Отчёт — только исключения; совпадения видны в счётчиках прогона.
- `BankApi` — мок: настоящий банк потребовал бы OAuth/mTLS и подписи вебхука.

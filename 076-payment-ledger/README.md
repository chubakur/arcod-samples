# 076 — Payment Ledger

Мультивалютный платёжный леджер: счёт, идемпотентное пополнение, перевод
между счетами одной транзакцией, Go-гард на квитанции из S3, батч-аналитика в
ClickHouse, CSV-выписка от Python и live-лента по websocket. Три рантайма
(Node, Go, Python), три фоновых консьюмера и семь внешних систем.

Это не «сервис + kv»: перевод проходит через Postgres (два баланса, две
проводки, outbox), S3 (квитанция), Redis (очередь и live), Go-консьюмер,
Python-консьюмер, ClickHouse и почту. Каждый шаг оставляет наблюдаемый след.

## Компоненты

| Компонент | Роль | Provider |
|-----------|------|----------|
| Api (Node) | HTTP-дверь и единственный SQL-писатель: счета, пополнения, переводы, выписки, аналитика, live-лента; консьюмеры finalizeTransfer, loadAnalytics, finalizeStatement | postgres, redis (kv + queue + stream), clickhouse, s3, keycloak, mailpit, FX-mock |
| Guard (Go) | Консьюмер transfer_recorded: читает квитанцию из S3 по тому же ключу, что записал Node, ищет regexp'ом номера карт, приватные ключи и AWS-ключи, публикует вердикт | s3, redis (queue) |
| Books (Python) | Консьюмер statement_requested: читает снимок проводок из S3, собирает CSV, кладёт обратно в S3, двигает Redis-счётчик и публикует statement_ready | s3, redis (kv + queue) |
| PostgreSQL | Account, Entry, Transfer, Statement, arcod_outbox | sql |
| Redis | Очереди transfer_recorded, transfer_screened, analytics_requested, statement_requested, statement_ready; kv-claim идемпотентности; live-топики account:<id> | kv, queue, stream |
| MinIO/S3 | receipts/<transfer>.json, statement-sources/<statement>.json, statements/<statement>.csv | blob |
| ClickHouse | TransferEvent — по строке на перевод, TTL 180 дней | olap |
| Keycloak | JWT с email, роли не нужны; realm arcod, пользователи ann/ben/cat | identity |
| Mailpit | письмо при открытии счёта, при флаге перевода и о готовой выписке | mail |
| FX mock | POST /rate на :9097; GBP/USD отвечает 503, чтобы тело поймало сбой | endpoint |

Внешних систем семь: Postgres, Redis, MinIO/S3, ClickHouse, Keycloak,
Mailpit и FX-мок. Фоновых заданий пять: Go screen; Node finalizeTransfer,
loadAnalytics, finalizeStatement; Python statement.

    POST /v1/transfers -> Api (Node) -- transactional --+ Account -amount
                                                        + Account +amount
                                                        + Transfer(pending)
                                                        + Entry(debit), Entry(credit)
                                                        + receipts/<id>.json -> S3
                                                        + outbox: transfer_recorded
                                                                  |
                                                                  v
                                                         Guard (Go) -- BlobGet(receipt)
                                                                  | regexp: card/key
                                                                  + transfer_screened
                                                                           |
                                                                           v
                                                         Api.finalizeTransfer -- phase cleared/flagged
                                                                           + live account:<id>
                                                                           + mail при flagged

    POST /v1/analytics/rebuild -> analytics_requested -> Api.loadAnalytics -> ClickHouse
    POST /v1/statements        -> statement_requested -> Books (Python) -- CSV в S3
                                                                      + statement_ready
                                                                           |
                                                                           v
                                                         Api.finalizeStatement -- mail + phase ready

## API

| Метод и путь | Что делает |
|--------------|------------|
| GET /v1/ping | health |
| ANY /v1/echo/* | эхо request(): method, path, suffix, query, x-api-key, authorization |
| POST /v1/accounts | открыть счёт; владелец и email — из JWT |
| GET /v1/accounts/:id | счёт; чужой — 403 |
| POST /v1/accounts/:id/topups | идемпотентное пополнение; io.claim на ключе |
| POST /v1/transfers | перевод одной транзакцией: два баланса, две проводки, квитанция, outbox |
| GET /v1/transfers/:id | перевод и вердикт гарда |
| POST /v1/quote | курс от FX; при 503 — документированный fallback |
| POST /v1/statements | запросить выписку за YYYY-MM (202) |
| GET /v1/statements/:id | состояние выписки |
| GET /v1/analytics?period=YYYY-MM | count(distinct id) и сумма из ClickHouse |
| POST /v1/analytics/rebuild | перелить переводы в ClickHouse (202) |
| WS /ws?topic=account:<id> | live-лента; токен в Authorization: Bearer (браузерный ?token= сломан — #114) |

## Запуск

    arcod check
    arcod build --impl --port 8097
    docker compose -f .arcod/build/docker-compose.yml build
    arcod run --impl --port 8097     # или ./smoke.sh

./smoke.sh поднимает FX-мок на :9097, собирает и запускает compose,
получает токены ann/ben, прогоняет все проверки и заканчивается PASS.
Остановка: arcod run --down --impl или
docker compose -f .arcod/build/docker-compose.yml down -v.

## Опыт использования Arc

Что сработало:

- auth transactional op: дебет, кредит, две проводки и outbox — одна
  транзакция; недостаток средств на guard'е даёт 409 и ничего не двигает.
- io.claim (SET NX): два одновременных пополнения с одним idempotencyKey
  дают один баланс; второй запрос возвращает ту же проводку.
- request() + ANY /v1/echo/*: method, path, suffix, query и заголовки
  читаются без параметров в контракте.
- auth stream op canJoin: handshake проверяет JWT и членство в топике;
  аноним — 401, чужой — 403, владелец — 101. Но только с заголовком
  Authorization; ?token= теряет актора (#114).
- actor().email: письмо при открытии счёта уходит на email из JWT, тело
  запроса его не содержит.
- Go-тело: io.BlobGet читает объект, записанный Node, по одному и тому же
  ключу без префикса objects/; regexp импортируется автоматически.
- Python-тело: io.blobGet, io.blobPut и io.counter работают; io.sql и io.kv
  в одном сервисе проходят check (A115 больше нет), но runtime блокирует
  #110.

Чего не хватило (issue):

- #109 (regressed): io.olapAppendMany есть в сгенерированном рантайме,
  check/build его принимают, но makeIo не выставляет метод — job падает
  "io.olapAppendMany is not a function" и уходит в dead letter. Обход в
  примере — io.olapAppend в цикле.
- #110 (regressed): Python sql-сервис встраивает в MIGRATIONS **все** типы
  модуля как таблицы (AccountAck, Analytics, Echo, JobAck, Quote, Receipt,
  Stats, TransferAck, TransferEvent, OpenInput). Второй SQL-сервис на общей
  базе падает на arcod_migrations: "migration 0003 (accountack) was edited
  after it was applied: checksum mismatch". Обход — Python не объявляет sql,
  а получает снимок проводок из S3; поэтому "два SQL-рантайма" в примере не
  проверены.
- #113: Python-тело не может импортировать csv (allowlist: base64,
  datetime, hashlib, hmac, json, math, re). CSV собран вручную.
- #114: websocket ?token= проверяется для 401, но актор не кладётся в
  запрос: canJoin видит io.actor() === null и отвечает 403 даже владельцу.
  Поэтому smoke использует серверный клиент с Authorization.
- Мелочь: тег docker-образа не меняется вместе с планом миграций, поэтому
  smoke делает docker compose build перед up (ср. закрытый #25).

## Проверки

smoke.sh проверяет: check (0 ошибок, нет W048), оба health, 401 на пустой
анонимный create, request(), три статуса websocket (401/403/101), live
событие, два гонящихся пополнения (один баланс), перевод и два баланса,
овердрафт 409 без изменений, FX и fallback, Go-гард с картой в memo
(flagged, risk >= 60), аналитику (2 перевода, 7500), выписку Python
(3 строки, 2500, CSV в S3, счётчик 1), три письма, 404 и 403. В конце — PASS.

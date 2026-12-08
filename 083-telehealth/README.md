# 083 — Telehealth Visit Control

Телемедицинская платформа: пациент записывается на приём, страховщик проверяет
покрытие, визит идёт в видео-комнате с live-лентой, рецепт проверяется на
аллергии, а страховой claim собирается и разбирается асинхронно.

Это не «сервис + kv»: **шесть внешних систем**, **три рантайма** и **пять
фоновых консьюмеров**.

## Компоненты

```
 patient ── POST /v1/appointments ──► Api (Node) ── Insurer.eligibility (HTTP)
                                        │  Patient, Appointment, Prescription, Claim
                                        │  ключи Redis, S3, письма, live-топик
                                        ▼
                                  appointment_reminder (delayed)
                                        │
                                        ▼
                                  sendReminder (Node) ── mail

 visit notes ── S3 visits/<id>/notes.txt
                                        │ claim_requested
                                        ▼
                                  Claims (Python)
                                  notes + csv → claims/<id>.csv
                                        │ claim_prepared
                                        ▼
                                  adjudicateClaim (Node) ── Insurer.claims (HTTP)
                                                             │
                                                             ├─ Claim settled
                                                             ├─ mail с квитанцией
                                                             └─ live: session:<id>

 prescription_requested ──► Pharmacist (Go)
                            Patient.allergies + Prescription
                            status approved/rejected
                                 │ prescription_reviewed
                                 ▼
                            prescriptionResult (Node) ── mail
```

* **Api (Node)** — единственная дверь: пациенты, записи, видео-комната,
  live-топик, рецепты, claim-строки, письма и вызовы вендоров.
* **Pharmacist (Go)** — консьюмер `prescription_requested`: читает пациента и
  рецепт record-глаголами, сравнивает препарат со списком аллергий, пишет
  вердикт и публикует `prescription_reviewed`.
* **Claims (Python)** — консьюмер `claim_requested`: читает заметки визита из
  S3, собирает CSV-документ claim через stdlib `csv` и публикует
  `claim_prepared`.

Пять консьюмеров: `Pharmacist.reviewPrescription`, `Claims.submitClaim`,
`Api.adjudicateClaim`, `Api.prescriptionResult`, `Api.sendReminder`.

## Внешние системы и провайдеры

| Компонент | Provider | Где используется |
|---|---|---|
| `store: sql` | PostgreSQL 16 | Patient, Appointment, Prescription, Claim |
| `events: queue` | Redis 7 | `appointment_reminder`, `prescription_requested`, `claim_requested`, `claim_prepared`, `prescription_reviewed` |
| `cache: kv` | Redis 7 | TTL-кеш для ключей идемпотентности (объявлен; в smoke не нужен) |
| `live: stream` | Redis pub/sub | websocket-топик `session:<appointmentId>` |
| `files: blob` | MinIO / S3 (moto) | `visits/<id>/notes.txt`, `claims/<id>.csv` |
| `auth: identity` | Keycloak 26 | JWT, `actor()`, `?token=` в websocket |
| `mail: mail` | Mailpit | подтверждение, напоминание, покрытие, рецепт, квитанция |
| `Insurer` | vendor mock (HTTP) | `POST /eligibility`, `POST /claims` |
| `VideoVendor` | vendor mock (HTTP) | `POST /rooms` |
| `uuid: ids` | local | идентификаторы |

Итого **6 внешних систем**: Postgres, Redis, S3, Keycloak, Mailpit и мок
вендоров (страховщик + видео). Redis считается одной системой, хотя несёт три
роли (kv, queue, stream).

## API

| Метод и путь | Что делает |
|---|---|
| `POST /v1/patients` | регистрирует пациента; email берётся из токена |
| `POST /v1/appointments` | бронирует слот, вызывает страховщика, ставит напоминание |
| `GET /v1/appointments/:appointmentId` | карточка визита |
| `POST /v1/appointments/:appointmentId/session` | создаёт видео-комнату, переводит визит в `live` |
| `POST /v1/appointments/:appointmentId/end` | кладёт заметки в S3, открывает claim, публикует `claim_requested` |
| `POST /v1/appointments/:appointmentId/prescriptions` | создаёт рецепт в статусе `pending` |
| `GET /v1/prescriptions/:prescriptionId` | статус проверки рецепта |
| `GET /v1/claims/:claimId` | статус и суммы claim |
| `GET /v1/stats` | пациенты, визиты, текущие статусы, claims, одобренная сумма |
| `GET /healthz`, `GET /v1/ping` | здоровье Node-двери, Go и Python-сервисов |
| `ws /ws?topic=session:<id>&token=<jwt>` | live-лента визита; `canJoin` проверяет владельца |

Ошибки: `Unauthorized` 401, `Forbidden` 403, `NotFound` 404, `Invalid` 400,
`Conflict` 409, `Unavailable` 503. Повторная регистрация member id — 409.
Повторный слот того же клинициста — 409. `startSession` до покрытия — 400.

## Запуск

```bash
cd 083-telehealth
node /path/to/arcod/bin/arcod.mjs check
node /path/to/arcod/bin/arcod.mjs build --impl --port 8093
node mocks/vendors.mjs 9099 &
node /path/to/arcod/bin/arcod.mjs run --impl --port 8093
./smoke.sh
```

Если `arcod` уже в PATH, можно без `node .../arcod.mjs`. `smoke.sh` сам
убивает старые контейнеры, чистит `.arcod`, собирает, поднимает мок, ждёт
Node/Go/Python и прогоняет весь сценарий. Остановка:

```bash
node /path/to/arcod/bin/arcod.mjs run --down --impl
# или
docker compose -f .arcod/build/docker-compose.yml down -v
```

Порты: Api 8093, Go Pharmacist 8094, Python Claims 8095, мок 9099.

## Сценарий smoke

1. `check` — 0 ошибок; `build --impl`; три контейнера и мок.
2. Анонимная регистрация — 401; регистрация `M-100` — 201; повтор — 409.
3. Бронирование: страховщик отвечает `eligible=1`, copay 2500, визит `covered`.
4. Через 3 секунды приходит отложенное напоминание, `reminderSent=1`.
5. `M-DENY` бронируется как `denied`; `startSession` — 400.
6. `startSession` создаёт комнату у видео-вендора, визит `live`.
7. Websocket с `?token=` открывается и получает `ready` (проверка #114).
8. `endSession`: заметки в S3, claim `pending`; Python пишет CSV и публикует
   `claim_prepared`; Node вызывает страховщика, claim `settled`, approved 10500,
   patient 1500, письмо с квитанцией.
9. Go одобряет `amoxicillin` и отклоняет `penicillin` (аллергия), письма уходят.
10. `stats`: 2 пациента, 2 визита, 1 settled, 1 claim, 10500 approved.

## Опыт использования Arc

* **Три рантайма на одном модуле.** Node — дверь и SQL/stream/mail; Go —
  консьюмер с `StoreFetch`/`StoreUpdate` и `QueuePublish`; Python — консьюмер с
  `blobGet`/`blobPut`/`publish`. Один и тот же Patient/Appointment видят все.
* **Go пишет строки.** `StoreUpdate("prescription", ...)` и `StoreFetch`
  работают на Postgres без Node-хелперов: вердикт рецепта — строка, не лог.
* **Python stdlib `csv`.** Claim-документ собирается `csv.writer` в `_Sink`;
  ручное экранирование не нужно (проверка #113).
* **`?token=` в websocket.** `canJoin` видит `actor()` и при query-токене:
  владелец получает `ready`, аноним — 401 (проверка #114).
* **Отложенное сообщение.** Напоминание — `queuePublishLater`, а не таблица
  таймеров; оно переживает рестарт.
* **`check` чист, но W012.** 13 предупреждений «нет примеров» на операциях;
  ошибок 0. Примеры не добавляли, чтобы не раздувать спеку.
* **Ловушка `io.publish`.** В Node это live-публикация, очередь —
  `io.queuePublish`; в Python `io.publish` — очередь. Пока писали
  `claim_requested`, сообщение ушло в websocket и потерялось; `check` молчал
  (#132).
* **Endpoint только у front-сервиса.** Go/Python не получили `INSURER_URL` в
  compose, поэтому вызовы страховщика и видео остались в Node, а Go/Python
  работают через SQL/S3/очередь (#131). Мультиязычный сценарий «Go сам зовёт
  страховщика» сегодня не собирается без хака.

## Чего не хватило

| Пункт | Issue |
|---|---|
| `bind Insurer -> endpoint(url:)` попадает в compose только front-сервису; Go/Python-консьюмер не может вызвать внешний сервис (`INSURER_URL is empty`); `uses Insurer: endpoint` даёт A009/A115 | [#131](https://github.com/chubakur/arcod/issues/131) |
| Node `io.publish` — это stream, очередь — `io.queuePublish`; Python `io.publish` — очередь. Перепутанный глагол проходит `check` и молча теряет сообщение | [#132](https://github.com/chubakur/arcod/issues/132) |

Оба пробела обойдены в примере: вендоры вызываются из Node, очередь — только
через `io.queuePublish`/`io.publish` того рантайма, где это очередь.

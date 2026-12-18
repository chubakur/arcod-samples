# 098 — Airport slot coordinator: заявки авиакомпаний, ёмкость полос, сезонный клиринг

Координатор слотов аэропорта на сезон: авиакомпании регистрируются с
историческими правами (grandfathering), координатор заводит аэропорт с
почасовой ёмкостью полос и ночным комендантским часом и открывает сезон.
Авиакомпании подают заявки на слоты. Node Api — дверь и единственный
писатель SQL: снимает снапшоты сезона и заявки в S3 и публикует
`slot_requested`. Go Capacity читает снапшоты, отбивает комендантский час,
атомарно захватывает почасовые единицы полосы в Redis KV и пишет
`checked/<requestId>.json`. Python Clearing для принятых слотов
подтверждает полосу и сбор через внешний SlotATC (`io.remote`), считает
приоритет и стоимость, пишет allocation JSON/CSV в S3, добавляет
`SlotMetric` в ClickHouse и публикует `allocation_ready`. Node job фенсит
заявку, создаёт `Allocation`, обновляет счётчики сезона и отправляет
письмо. Координатор публикует CSV расписания сезона из S3.

## Компоненты

```
 airline ──POST /v1/seasons/:id/requests──▶ Api (Node)
                                             │ SlotRequest(queued) + requests/<id>.json
                                             │ slot_requested
                                             ▼
                                      Capacity (Go)
                                             │ читает seasons/<id>.json и requests/<id>.json
                                             │ curfew + KV.Claim(slot:<season>:<hour>:<idx>)
                                             │ checked/<requestId>.json
                                             │ request_checked
                                             ▼
                                      Clearing (Python)
                                             │ POST /v1/confirm (SlotATC, внешний HTTP)
                                             │ allocations/<id>.json + .csv
                                             │ SlotMetric → ClickHouse
                                             │ allocation_ready
                                             ▼
                                      Api job postAllocation (Node)
                                             │ SlotRequest queued→allocated/partial/…
                                             │ Allocation + Season counters
                                             │ mail Slot decision
                                             ▼
                                      coordinator: POST /v1/seasons/:id/publish
                                             │ schedules/<seasonId>.csv в S3
                                             │ Season open→published
                                             ▼
      PostgreSQL · Redis (cache+queue) · MinIO/S3 · Keycloak · Mailpit ·
      ClickHouse · SlotATC (мок внешнего ATC-сервиса)
```

### Компонент → provider

| Компонент | Язык | Provider / внешняя система |
|---|---|---|
| Api | Node.js | PostgreSQL (SQL), Redis (cache + queue), MinIO/S3, Keycloak (identity), Mailpit (mail), ClickHouse (OLAP), локальный ids |
| Capacity | Go | Redis KV + queue, MinIO/S3 |
| Clearing | Python | Redis queue, MinIO/S3, ClickHouse (OLAP), внешний HTTP SlotATC |

Внешние системы (7): PostgreSQL, Redis (cache + queue), MinIO/S3, Keycloak,
Mailpit, ClickHouse и внешний HTTP-сервис SlotATC (мок `mocks/atc.mjs`).
Три рантайма, три фоновых консьюмера: `slot_requested` → Go,
`request_checked` → Python, `allocation_ready` → Node job.

## Модель

* `Airline` — авиакомпания, id = Keycloak subject, `code` (2–3 символа),
  `historySlots` — исторические слоты (grandfathering).
* `Airport` — аэропорт: `code` (IATA), `capacityPerHour`, `curfewStart`,
  `curfewEnd`.
* `Season` — сезон аэропорта: `code` (S26/W26), даты, снимок ёмкости и
  комендантского часа, `state` (open → published), счётчики `requests`,
  `grantedSlots`, `waitlisted`, `rejected`.
* `SlotRequest` — заявка: `flightNumber`, `hour`, `requestedSlots`,
  `priority` (grandfather/new), `state` (queued → allocated/partial/
  waitlisted/rejected), `grantedSlots`, `allocationStatus`, `reason`,
  `runway`, `slotCode`, `chargeCents`, ключи `checkedKey`,
  `allocationKey`, `csvKey` в S3.
* `Allocation` — строка на заявку (`unique requestId`): те же поля плюс
  `priorityScore`.
* `SlotMetric` (ClickHouse) — метрика клиринга с `idempotencyKey`.

Правила Capacity (Go): час вне 0..23 → `rejected/invalid_hour`; час в
комендантском интервале (ночной переход `start > end`) → `rejected/curfew`;
иначе для каждой запрошенной единицы ищется свободный индекс
`1..capacityPerHour` и захватывается `KV.Claim(slot:<season>:<hour>:<idx>)`
на 30 дней. Полная выдача → `accepted/ok`, часть →
`partial/partial_capacity`, ноль → `waitlisted/capacity`.

Правила Clearing (Python): для `accepted`/`partial` зовёт
`SlotATC.confirm(airportCode, hour, slots)`; мок возвращает полосу по
чётности часа (`09L` для чётных, `27R` для нечётных), `slotCode`
`S26-<airport>-<hh>-<slots>` и `chargeCents = slots * 120`. Если
подтверждено меньше — статус становится `partial`/`waitlisted`.
`priorityScore = (grandfather ? 100 : 50) + grantedSlots * 10`. Для
`waitlisted`/`rejected` SlotATC не вызывается.

## API

| Метод | Путь | Роль | Назначение |
|---|---|---|---|
| GET | `/v1/ping` | — | health |
| POST | `/v1/airlines` | airline | регистрация авиакомпании |
| GET | `/v1/airline` | airline | свой профиль |
| POST | `/v1/airports` | coordinator/admin | аэропорт: ёмкость и комендантский час |
| GET | `/v1/airports` | все | список аэропортов |
| POST | `/v1/seasons` | coordinator/admin | открыть сезон + снапшот в S3 |
| GET | `/v1/seasons/:id` | все | карточка сезона |
| GET | `/v1/seasons` | все | список сезонов |
| POST | `/v1/seasons/:id/requests` | airline | заявка на слоты → S3 → очередь |
| GET | `/v1/requests/:id` | airline (своя)/coordinator/admin | заявка и решение |
| GET | `/v1/requests/:id/allocation.csv` | airline (своя)/coordinator/admin | CSV аллокации из S3 |
| POST | `/v1/seasons/:id/publish` | coordinator/admin | CSV расписания + published |
| GET | `/v1/seasons/:id/schedule.csv` | все | CSV расписания сезона |
| GET | `/v1/board` | admin | счётчики SQL + суммы + ClickHouse |

## Запуск

```bash
arcod check .
arcod build --impl .
# внешний ATC-мок для Python-консьюмера (в smoke поднимается сам)
node mocks/atc.mjs 9094 &
arcod run --impl --port 8091 .   # Api 8091, Capacity 8092, Clearing 8093
./smoke.sh                        # сборка, запуск, HTTP-проверки, PASS
# остановка
arcod run --down --impl .
# или
docker compose -f .arcod/build/docker-compose.yml down -v
```

`smoke.sh` проверяет: аноним 401, роли (coordinator не может
registerAirline, airline — registerAirport/createSeason/publishSeason),
дубликаты 400/409, два аэропорта и два сезона; 6 заявок: полная выдача
SU101 (2/2, 09L, 240 центов, grandfather), waitlist DP202 (час 8 занят),
DP203 (1/1, 27R, 120), SU303 (час 23 — curfew rejected), DP404 (2/2,
240), частичная SU505 (3 запрошено / 2 выдано, 27R, 240); CSV аллокации,
6 писем Slot decision, 4 вызова SlotATC (7 слотов), счётчики сезона
(requests 6, granted 7, waitlisted 1, rejected 1), публикация сезона,
CSV расписания из 4 выданных заявок (waitlisted не попал), запрет заявки
на published сезон, борд 2/2/2/6/6/3/1/1/1/7/840/6. На чистом компиляторе
`b7f7b58` (origin/main, worktree `/tmp/arcod-verify`): `check` 0 ошибок
(16 W012), `smoke.sh` PASS.

## Опыт использования Arc

* Три рантайма в одном модуле: Node `Api`, Go `Capacity`, Python
  `Clearing`; Go читает S3-снапшоты Node (`seasons/`, `requests/`),
  Python читает `checked/` Go и пишет `allocations/`, Node отдаёт CSV
  байтами через `blobGetBytes` — межъязыковой адрес объекта один (#93).
* Go Capacity использует `io.KV.Claim` с TTL для атомарного захвата
  почасовых полос; эффект `cache.counter` проходит `check` и захват
  работает без ручного счётчика.
* Python Clearing на холодном старте зовёт внешний SlotATC через
  `io.remote("SlotATC", "confirm", {...})` — POST с JSON-телом из
  Python-джоба; URL приходит из `bind SlotATC -> endpoint(url:
  "http://localhost:9094")` (#131), Errno 101/-2 не воспроизводится
  (#143). 4 вызова, 7 слотов.
* Python Clearing пишет `SlotMetric` в ClickHouse через `io.olapAppend` с
  `idempotencyKey`; `uses analytics: olap` у Python проходит `check`
  (#150).
* Очередь типизирована: поля сообщений `slot_requested`,
  `request_checked`, `allocation_ready` совпадают с параметрами job;
  W057 не срабатывает.
* Node фенсит `SlotRequest` через `updateWhere {id, state:'queued'}` и
  `unique Allocation.requestId` — повторная доставка `allocation_ready`
  не создаёт вторую строку и не удваивает счётчики сезона.
* `io.count`/`io.aggregate` по `Allocation` и `io.olapSelect` по
  `SlotMetric` в `board` сходятся: 6 заявок, 7 выданных слотов, 840
  центов, 6 метрик.

### На чём построено (возможности Arcod из закрытых issue)

На момент написания примера открытых issue в `arcod` не было: все
перечисленные возможности уже закрыты и доступны в текущем компиляторе,
поэтому раздел фиксирует, какие именно закрытые issue использует сценарий.

| Возможность | Где в примере | Issue |
|---|---|---|
| Python-джоб зовёт внешний HTTP на холодном старте (`io.remote`) | Clearing зовёт SlotATC | #143 (fixed) |
| Compose отдаёт URL внешнего сервиса Python-консьюмеру | Clearing получает `SLOT_ATC_URL` из bind `SlotATC` | #131 (fixed) |
| Python-кит с OLAP (`io.olapAppend`) | Clearing пишет `SlotMetric` в ClickHouse | #150 (fixed) |
| Go-консьюмер читает blob | Capacity читает `seasons/<id>.json` и `requests/<id>.json` | #76 (fixed) |
| Межъязыковой адрес S3-объекта | Node пишет `seasons/`/`requests/`, Go читает, Python читает `checked/` | #93 (fixed) |

Новых issue не требовалось: пробелов в текущем `arcod` пример 098 не выявил.

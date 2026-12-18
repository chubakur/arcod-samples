# 099 — Waste registry: лицензии перевозчиков, веса, талоны полигона, экомониторинг

Реестр отходов: лицензированные перевозчики (carriers) подают манифесты на
размещение отходов на полигонах (sites). Регулятор заводит полигоны с
суточным лимитом веса, принимаемыми классами отходов и тарифом. Node Api —
дверь и единственный писатель SQL: проверяет срок лицензии перевозчика,
снимает снапшот манифеста в S3 и публикует `manifest_submitted`. Go
Inspector читает снапшоты полигона и манифеста, проверяет класс отходов по
лицензии перевозчика и разрешению полигона, атомарно ведёт суточную квоту
веса в Redis KV и пишет `checked/<manifestId>.json`. Python Monitor для
принятого веса вызывает внешний LandfillGate (талон на размещение), считает
тариф полигона плюс эко-сбор шлюза, пишет ticket JSON/CSV в S3, добавляет
`EcoMetric` в ClickHouse и публикует `ticket_ready`. Node job фенсит
манифест, создаёт `Disposal`, обновляет счётчики полигона и шлёт письмо
перевозчику. Регулятор публикует CSV-отчёт полигона из S3.

## Компоненты

```
 carrier ──POST /v1/sites/:id/manifests──▶ Api (Node)
                                            │ Manifest(queued) + manifests/<id>.json
                                            │ manifest_submitted
                                            ▼
                                     Inspector (Go)
                                            │ читает sites/<id>.json и manifests/<id>.json
                                            │ классы + KV.GetRaw/IncrTTL(quota:<site>:<day>)
                                            │ checked/<manifestId>.json
                                            │ manifest_checked
                                            ▼
                                     Monitor (Python)
                                            │ POST /v1/ticket (LandfillGate, внешний HTTP)
                                            │ tickets/<id>.json + .csv
                                            │ EcoMetric → ClickHouse
                                            │ ticket_ready
                                            ▼
                                     Api job finalizeManifest (Node)
                                            │ Manifest queued→accepted/partial/rejected
                                            │ Disposal + Site counters
                                            │ mail Waste manifest decision
                                            ▼
                                     regulator: POST /v1/sites/:id/report
                                            │ reports/<siteId>.csv в S3
                                            ▼
     PostgreSQL · Redis (cache+queue) · MinIO/S3 · Keycloak · Mailpit ·
     ClickHouse · LandfillGate (мок внешнего шлюза полигона)
```

### Компонент → provider

| Компонент | Язык | Provider / внешняя система |
|---|---|---|
| Api | Node.js | PostgreSQL (SQL), Redis (cache + queue), MinIO/S3, Keycloak (identity), Mailpit (mail), ClickHouse (OLAP), локальный ids |
| Inspector | Go | Redis KV + queue, MinIO/S3 |
| Monitor | Python | Redis queue, MinIO/S3, ClickHouse (OLAP), внешний HTTP LandfillGate |

Внешние системы (7): PostgreSQL, Redis (cache + queue), MinIO/S3, Keycloak,
Mailpit, ClickHouse и внешний HTTP-сервис LandfillGate (мок
`mocks/landfill.mjs`). Три рантайма, три фоновых консьюмера:
`manifest_submitted` → Go, `manifest_checked` → Python, `ticket_ready` →
Node job.

## Модель

* `Carrier` — перевозчик, id = Keycloak subject, `code`, `licenseNo`,
  `licenseUntil` (YYYY-MM-DD), `classes` (CSV из A/B/C).
* `Site` — полигон: `code`, `dailyLimitKg`, `acceptedClasses`,
  `priceCentsPerKg`, счётчики `manifests`, `acceptedKg`, `rejectedKg`,
  `feeCents`.
* `Manifest` — манифест: `siteId`, `carrierId`, `reference`, `wasteClass`,
  `weightKg`, `state` (queued → accepted/partial/rejected), `acceptedKg`,
  `rejectedKg`, `reason`, `ticketNo`, `gate`, `levyCents`, `feeCents`,
  ключи `checkedKey`, `ticketKey`, `csvKey` в S3.
* `Disposal` — строка на манифест (`unique manifestId`) с талоном и сбором.
* `EcoMetric` (ClickHouse) — метрика экомониторинга с `idempotencyKey`.

Правила Inspector (Go): вес < 1 → `rejected/invalid_weight`; класс не в
лицензии перевозчика → `rejected/class_not_permitted`; класс не принимается
полигоном → `rejected/class_not_allowed`. Иначе суточная квота
`quota:<siteId>:<day>`: свободно ≤ 0 → `rejected/daily_limit`; вес больше
остатка → `partial/partial_limit`, принято ровно `availableKg`; иначе
`accepted/ok`. Принятый вес увеличивает квоту через `KV.IncrTTL` на 48 ч.

Правила Monitor (Python): для `acceptedKg > 0` зовёт
`LandfillGate.issueTicket(siteCode, wasteClass, acceptedKg)`; мок выдаёт
`ticketNo = T-<site>-<000N>`, гейт по чётности вызова (`GATE-1`/`GATE-2`) и
эко-сбор `levyCents = acceptedKg * 2`. `baseFeeCents = acceptedKg *
priceCentsPerKg`, `feeCents = baseFeeCents + levyCents`. Для отклонённых
шлюз не вызывается.

## API

| Метод | Путь | Роль | Назначение |
|---|---|---|---|
| GET | `/v1/ping` | — | health |
| POST | `/v1/carriers` | carrier | регистрация перевозчика и лицензии |
| GET | `/v1/carrier` | carrier | свой профиль |
| POST | `/v1/sites` | regulator/admin | полигон: лимит, классы, тариф |
| GET | `/v1/sites` | все | список полигонов |
| GET | `/v1/sites/:siteId` | все | карточка полигона и счётчики |
| POST | `/v1/sites/:siteId/manifests` | carrier | манифест → S3 → очередь |
| GET | `/v1/manifests/:manifestId` | carrier (свой)/regulator/admin | манифест и решение |
| GET | `/v1/manifests/:manifestId/ticket.csv` | carrier (свой)/regulator/admin | CSV талона из S3 |
| POST | `/v1/sites/:siteId/report` | regulator/admin | CSV отчёта полигона в S3 |
| GET | `/v1/sites/:siteId/report.csv` | regulator/admin | CSV отчёта из S3 |
| GET | `/v1/board` | admin | счётчики SQL + агрегаты + ClickHouse |

## Запуск

```bash
arcod check .
arcod build --impl .
# внешний шлюз полигона (в smoke поднимается сам)
node mocks/landfill.mjs 9095 &
arcod run --impl --port 8091 .   # Api 8091, Inspector 8092, Monitor 8093
./smoke.sh                        # сборка, запуск, HTTP-проверки, PASS
# остановка
arcod run --down --impl .
# или
docker compose -f .arcod/build/docker-compose.yml down -v
```

`smoke.sh` проверяет: аноним 401, роли (regulator не может
registerCarrier, carrier — registerSite/submitManifest/publishReport),
дубликаты 400/409, просроченная лицензия ben → 409; 3 перевозчика, 2
полигона; 6 манифестов: M1 ann/PLN 400 кг accepted (T-PLN-0001, GATE-1,
levy 800, fee 5600), M2 dan/PLN класс C → rejected class_not_allowed,
M3 ann/PLN 700 кг → partial 600/100 (`partial_limit`, T-PLN-0002, GATE-2,
fee 8400), M4 dan/PLS 200 кг accepted (T-PLS-0003, GATE-1, fee 3400),
M5 dan/PLN 100 кг → rejected daily_limit, M6 ann/PLS 500 кг → partial
300/200 (T-PLS-0004, GATE-2, fee 5100); CSV талона, 6 писем Waste manifest decision; 4 вызова LandfillGate (1500 кг); счётчики
полигонов PLN 4/1000/500/14000 и PLS 2/500/200/8500; отчёты CSV обоих
полигонов (по 2 принятых строки, отклонённые не попали); борд
3/2/6/6/2/2/2/1500/700/22500/6. На чистом компиляторе `b7f7b58`
(origin/main): `check` 0 ошибок (14 W012), `smoke.sh` PASS.

## Опыт использования Arc

* Три рантайма в одном модуле: Node `Api`, Go `Inspector`, Python
  `Monitor`. Go читает S3-снапшоты Node (`sites/`, `manifests/`), Python
  читает `checked/` Go и пишет `tickets/`, Node отдаёт CSV байтами через
  `blobGetBytes` — межъязыковой адрес объекта один (#93).
* Go Inspector ведёт суточную квоту веса через `io.KV.GetRaw` +
  `io.KV.IncrTTL` с TTL 48 ч; эффекты `cache.get/cache.set/cache.counter`
  проходят `check`. Квота считается по дню из снапшота манифеста, поэтому
  результат детерминирован независимо от момента обработки.
* Python Monitor на холодном старте зовёт внешний LandfillGate через
  `io.remote("LandfillGate", "issueTicket", {...})` — POST с JSON-телом из
  Python-джоба; URL приходит из `bind LandfillGate -> endpoint(url:
  "http://localhost:9095")` (#131), Errno 101/-2 не воспроизводится (#143).
* Python Monitor пишет `EcoMetric` в ClickHouse через `io.olapAppend` с
  `idempotencyKey`; `uses analytics: olap` у Python проходит `check`
  (#150).
* Очередь типизирована: поля сообщений `manifest_submitted`,
  `manifest_checked`, `ticket_ready` совпадают с параметрами job; W057 не
  срабатывает.
* Node фенсит `Manifest` через `updateWhere {id, state:'queued'}` и
  `unique Disposal.manifestId` — повторная доставка `ticket_ready` не
  создаёт вторую строку и не удваивает счётчики полигона.
* `io.count`/`io.aggregate` по `Disposal` и `io.olapSelect` по
  `EcoMetric` в `board` сходятся: 6 манифестов, 1500 кг принято, 700 кг
  отклонено, 22500 центов, 6 метрик.

### На чём построено (возможности Arcod из закрытых issue)

На момент написания примера открытых issue в `arcod` не было: все
перечисленные возможности уже закрыты и доступны в текущем компиляторе,
поэтому раздел фиксирует, какие именно закрытые issue использует сценарий.

| Возможность | Где в примере | Issue |
|---|---|---|
| Python-джоб зовёт внешний HTTP на холодном старте (`io.remote`) | Monitor зовёт LandfillGate | #143 (fixed) |
| Compose отдаёт URL внешнего сервиса Python-консьюмеру | Monitor получает `LANDFILLGATE_URL` из bind `LandfillGate` | #131 (fixed) |
| Python-кит с OLAP (`io.olapAppend`) | Monitor пишет `EcoMetric` в ClickHouse | #150 (fixed) |
| Go-консьюмер читает blob | Inspector читает `sites/<id>.json` и `manifests/<id>.json` | #76 (fixed) |
| Межъязыковой адрес S3-объекта | Node пишет `sites/`/`manifests/`, Go читает, Python пишет `tickets/`, Node отдаёт CSV | #93 (fixed) |

Новых issue не требовалось: пробелов в текущем `arcod` пример 099 не выявил.

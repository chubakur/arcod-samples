# 097 — Colocation power guard: контроль мощности и биллинг овердрафта ЦОД

Система колокейшна: клиент регистрируется, оператор заводит зал (hall) с
регионом и лимитом мощности, клиент создаёт контракт на стойки и
договорные киловатты. Батчи телеметрии умных PDU приходят NDJSON в S3;
Go-консьюмер Metering читает снимок контракта и батч, считает пиковую
мощность, энергию, минуты сверх лимита и перерасход Wh. Python-консьюмер
Settlement спрашивает у внешнего сервиса UtilityMeter тариф региона через
`io.remote` в Python-джобе, считает тяжесть и сумму овердрафта, пишет CSV и
метрику PowerMetric в ClickHouse. Node Api — дверь и единственный писатель
SQL: хранит клиентов, залы, контракты, батчи, оценки и счета, фенсит каждый
батч, шлёт письма о перерасходе и закрывает период счётом с CSV-файлом.

## Компоненты

```
 customer ──POST /v1/contracts/:id/batches──▶ Api (Node)
                                               │ Batch(queued) + NDJSON в S3
                                               │ reading_batch
                                               ▼
                                         Metering (Go)
                                               │ читает contracts/<id>.json и
                                               │ pdu/<batch>.ndjson из S3
                                               │ checked/<batch>.json
                                               │ meter_checked
                                               ▼
                                         Settlement (Python)
                                               │ GET /v1/tariff/:region
                                               │   (UtilityMeter, внешний HTTP)
                                               │ assessments/<batch>.json + .csv
                                               │ PowerMetric → ClickHouse
                                               │ assessment_ready
                                               ▼
                                         Api job postAssessment (Node)
                                               │ Batch queued→assessed (фенсинг)
                                               │ Assessment + Contract state
                                               │ mail Power overage alert
                                               ▼
                                         ops: POST /v1/contracts/:id/invoice
                                               │ Invoice + CSV в S3
                                               │ Contract invoiced + mail
                                               ▼
       PostgreSQL · Redis (cache+queue) · MinIO/S3 · Keycloak · Mailpit ·
       ClickHouse · UtilityMeter (мок внешнего тарифного сервиса)
```

### Компонент → provider

| Компонент | Язык | Provider / внешняя система |
|---|---|---|
| Api | Node.js | PostgreSQL (SQL), Redis (cache + queue), MinIO/S3, Keycloak (identity), Mailpit (mail), ClickHouse (OLAP), локальный ids |
| Metering | Go | Redis queue, MinIO/S3 |
| Settlement | Python | Redis queue, MinIO/S3, ClickHouse (OLAP), внешний HTTP UtilityMeter |

Внешние системы (7): PostgreSQL, Redis (cache + queue), MinIO/S3, Keycloak,
Mailpit, ClickHouse и внешний HTTP-сервис UtilityMeter (мок `mocks/meter.mjs`).
Три рантайма, три фоновых консьюмера: `reading_batch` → Go,
`meter_checked` → Python, `assessment_ready` → Node job.

## Модель

* `Customer` — клиент, id = Keycloak subject, email из токена.
* `Hall` — зал: `name`, `region`, `capacityKw`.
* `Contract` — контракт: `code`, `hallId/hallName/region`, `racks`,
  `contractedKw`, `state` (active → clear/over_budget → invoiced),
  `severity`, `peakWatts`, `totalEnergyWh`, `totalOverageWh`,
  `totalChargeCents`, `batches`.
* `Batch` — батч PDU: `pduId`, `readings`, `peakWatts`, `energyWh`,
  `overageWh`, `overLimitMinutes`, `contractedKw`, `state`
  (queued → assessed), `severity`, `chargeCents`, ключи
  `summaryKey`/`csvKey` в S3.
* `Assessment` — строка на батч (`unique batchId`): пик, энергия,
  перерасход, минуты сверх лимита, `severity`, `chargeCents`,
  `tariffCentsPerKwh`, `reason` (`within_budget`/`over_budget`).
* `Invoice` — счёт на контракт и период (`unique (contractId, period)`):
  `batches`, `energyWh`, `overageWh`, `chargeCents`, `csvKey`.
* `PowerMetric` (ClickHouse) — метрика оценки с `idempotencyKey`.

Правила Metering: `limitWatts = contractedKw * 1000`,
`energyWh = round(Σ(watts*minutes)/60)`,
`overageWh = round(Σ((watts-limitWatts)*minutes)/60)` для `watts > limit`,
минуты сверх лимита — сумма `minutes` таких сегментов.

Правила Settlement: `excessBp = (peak-limit)*10000/limit`; critical при
>= 180 мин или >= 20 %, major при >= 60 мин или >= 10 %, иначе minor при
любом превышении, иначе none. Тариф из UtilityMeter: `centsPerKwh` и
`escalationBp`; `chargeCents = round(overageWh * centsPerKwh *
(10000 + escalationBp) / 10_000_000)`. В моке `eu-north` —
18 cents/kWh + 250 bp, `eu-west` — 22 cents/kWh + 400 bp.

## API

| Метод | Путь | Роль | Назначение |
|---|---|---|---|
| GET | `/v1/ping` | — | health |
| POST | `/v1/customers` | customer | регистрация клиента |
| GET | `/v1/customer` | customer | свой профиль |
| POST | `/v1/halls` | ops/admin | зал: регион и лимит мощности |
| POST | `/v1/contracts` | customer | контракт + снимок в S3 |
| GET | `/v1/contracts/:id` | customer/ops/admin | карточка контракта |
| GET | `/v1/contracts` | ops/admin | список контрактов |
| POST | `/v1/contracts/:id/batches` | customer (свой) | NDJSON PDU → S3 → очередь |
| GET | `/v1/batches/:id` | customer/ops/admin | батч и результат |
| GET | `/v1/batches/:id/assessment.csv` | customer/ops/admin | CSV из S3 |
| POST | `/v1/contracts/:id/invoice` | ops/admin | закрыть период, счёт + CSV + письмо |
| GET | `/v1/invoices/:id` | customer/ops/admin | счёт |
| GET | `/v1/invoices/:id/file` | customer/ops/admin | CSV счёта из S3 |
| GET | `/v1/board` | admin | счётчики SQL + суммы + ClickHouse |

## Запуск

```bash
arcod check .
arcod build --impl .
# внешний тарифный сервис для Python-консьюмера (в smoke поднимается сам)
node mocks/meter.mjs 9097 &
arcod run --impl --port 8098 .   # Api 8098, Metering 8099, Settlement 8100
./smoke.sh                        # сборка, запуск, HTTP-проверки, PASS
# остановка
arcod run --down --impl .
# или
docker compose -f .arcod/build/docker-compose.yml down -v
```

`smoke.sh` проверяет: аноним 401, ops createContract 403, два клиента,
два зала, три контракта, minor (30 мин / 250 Wh → 5 центов), major
(60 мин / 1200 Wh → 22 цента), critical (180 мин / 18000 Wh → 412 центов),
CSV оценки, 3 письма Power overage alert, 3 вызова UtilityMeter
(`eu-north` ×2, `eu-west` ×1), счёт без оценок 409, два счёта (27 и 412
центов), CSV счёта, 2 письма Colocation invoice, запрет батча на
проинвоисированном контракте, борд 2/2/3/3/3/2/19450/439/1/1/1/3.
На чистом компиляторе `fdd75e5` (origin/main): `check` 0 ошибок
(16 W012), `smoke.sh` PASS.

## Опыт использования Arc

* Три рантайма в одном модуле: Node `Api`, Go `Metering`, Python
  `Settlement`; Go читает S3-объекты, записанные Node (`contracts/`,
  `pdu/`), без префиксных обходов; `checked/` читает Python.
* Python-джоб Settlement на холодном старте зовёт внешний HTTP через
  `io.remote("UtilityMeter", "tariff", ...)` — Errno 101/-2 не
  воспроизводится на чистом `fdd75e5` (#143), `UTILITY_METER_URL`
  приходит в контейнер из bind `endpoint(url: "http://localhost:9097")` (#131).
* Python-консьюмер пишет OLAP через `io.olapAppend("PowerMetric", …, {idempotencyKey})`;
  `uses analytics: olap` у Python проходит `check` (#150). Node `board`
  читает `PowerMetric` через `io.olapSelect`.
* Очередь типизирована: все поля сообщений совпадают с параметрами job;
  W057 не срабатывает. `io.blobGet/Put`, `io.queuePublish`, `io.remote`,
  `io.olapAppend` работают в одном Python-джобе.
* Node обновляет `Batch` только через `updateWhere {id, state:'queued'}`:
  повторная доставка `assessment_ready` не создаёт вторую `Assessment`.
* `io.count`/`io.aggregate` с `where` по `contractId` и `io.olapSelect` в
  `board` сходятся: 3 оценки, 19450 Wh перерасхода, 439 центов, 3 метрики.

### На чём построено (возможности Arcod из закрытых issue)

На момент написания примера открытых issue в `arcod` не было: все
перечисленные возможности уже закрыты и доступны в текущем компиляторе,
поэтому раздел фиксирует, какие именно закрытые issue использует сценарий.

| Возможность | Где в примере | Issue |
|---|---|---|
| Python-джоб зовёт внешний HTTP на холодном старте (`io.remote`) | Settlement зовёт UtilityMeter | #143 (fixed) |
| Python-кит с OLAP (`io.olapAppend`) | Settlement пишет `PowerMetric` в ClickHouse | #150 (fixed) |
| Compose отдаёт URL внешнего сервиса Python-консьюмеру | Settlement получает `UTILITY_METER_URL` | #131 (fixed) |
| Межъязыковой адрес S3-объекта | Node пишет `pdu/…`, Go читает тот же ключ | #93 (fixed) |

Новых issue не требовалось: пробелов в текущем `arcod` пример 097 не выявил.

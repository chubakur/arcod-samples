# 100 — Сеть аптек: рецепты, резервы, маркировка, возвраты, мок производителя

Сеть аптек: администратор заводит филиалы и препараты (GTIN, цена, страховое
покрытие), фармацевты принимают партии с кодами маркировки DataMatrix, вводят
рецепты и оформляют возвраты. Node Api — дверь и единственный писатель SQL:
снимает снапшоты рецепта, остатков и возврата в S3 и публикует события. Go
Labeler читает снапшоты, проверяет контрольную цифру GTIN в коде маркировки,
срок годности и остаток партии, атомарно клеймит рецепт в Redis KV и пишет
`checked/<prescriptionId>.json`. Python Dispenser зовёт внешний Manufacturer
(проверка партии), считает страховое покрытие и копей пациента, пишет этикетку
CSV, `prepared/<id>.json` и `DispenseMetric` в ClickHouse. Node job фенсит
рецепт, списывает остаток `StockLot`, создаёт `Dispense`, обновляет счётчики
филиала и шлёт письмо пациенту. Python Returner запрашивает RMA у
Manufacturer, пишет акт возврата CSV и `ReturnMetric`; Node job возвращает
партию на остаток (или отказывает) и шлёт письмо.

## Компоненты

```
 pharmacist ──POST /v1/prescriptions──▶ Api (Node)
                                         │ Prescription(pending) + prescriptions/<id>.json
                                         │ prescription_entered
                                         ▼
                                  Labeler (Go)
                                         │ читает prescriptions/<id>.json и stock/<branch>/<sku>.json
                                         │ GTIN check digit + expiry + qty, KV.Claim(rxcheck:<id>)
                                         │ checked/<prescriptionId>.json
                                         │ prescription_checked
                                         ▼
                                  Dispenser (Python)
                                         │ POST /v1/verify-batch (Manufacturer, внешний HTTP)
                                         │ labels/<id>.csv + prepared/<id>.json
                                         │ DispenseMetric → ClickHouse
                                         │ prescription_prepared
                                         ▼
                                  Api job finalizePrescription (Node)
                                         │ pending → dispensed/rejected, StockLot -= qty
                                         │ Dispense + Branch counters + mail
                                         ▼
 pharmacist ──POST /v1/prescriptions/:id/returns──▶ Api (Node)
                                         │ ReturnRequest(pending) + returns/<id>.json
                                         │ return_requested
                                         ▼
                                  Returner (Python)
                                         │ POST /v1/rma (Manufacturer, внешний HTTP)
                                         │ returns/<id>.csv + ReturnMetric → ClickHouse
                                         │ return_decided
                                         ▼
                                  Api job finalizeReturn (Node)
                                         │ pending → approved/rejected, StockLot += qty
                                         │ Prescription returned + Branch counter + mail
                                         ▼
 PostgreSQL · Redis (cache+queue) · MinIO/S3 · Keycloak · Mailpit ·
 ClickHouse · Manufacturer (мок внешнего производителя)
```

### Компонент → provider

| Компонент | Язык | Provider / внешняя система |
|---|---|---|
| Api | Node.js | PostgreSQL (SQL), Redis (cache + queue), MinIO/S3, Keycloak (identity), Mailpit (mail), ClickHouse (OLAP), локальный ids |
| Labeler | Go | Redis KV + queue, MinIO/S3 |
| Dispenser | Python | Redis queue, MinIO/S3, ClickHouse (OLAP), внешний HTTP Manufacturer |
| Returner | Python | Redis queue, MinIO/S3, ClickHouse (OLAP), внешний HTTP Manufacturer |

Внешние системы (7): PostgreSQL, Redis (cache + queue), MinIO/S3, Keycloak,
Mailpit, ClickHouse и внешний HTTP-сервис Manufacturer (мок
`mocks/manufacturer.mjs`). Три языка, пять фоновых консьюмеров:
`prescription_entered` → Go Labeler, `prescription_checked` → Python
Dispenser, `prescription_prepared` → Node job, `return_requested` → Python
Returner, `return_decided` → Node job.

## Модель

* `Branch` — филиал: `code`, `name`, `city`, счётчики `dispensed`,
  `returned`, `copayCents`, `coveredCents`.
* `Drug` — препарат: `sku`, `gtin` (14 цифр с контрольной цифрой GS1),
  `name`, `priceCents`, `insuranceCovered`.
* `StockLot` — партия в филиале: `branchId`, `drugSku`, `batchNo`,
  `markingCode` (DataMatrix `01<gtin>21<serial>`), `expiresOn`, `qty`,
  `state`.
* `Prescription` — рецепт: `number` (RX-0001), пациент, филиал, препарат,
  `quantity`, `state` (pending → dispensed/rejected → returned), `reason`,
  данные партии/маркировки/verify, суммы `unitPriceCents`, `totalCents`,
  `rebateCents`, `coveredCents`, `copayCents`, ключи S3.
* `Dispense` — строка выдачи (`unique prescriptionId`).
* `ReturnRequest` — возврат (`unique prescriptionId`): `reason`, `state`
  (pending → approved/rejected), `rmaNo`, `creditCents`, `actKey`.
* `DispenseMetric`, `ReturnMetric` (ClickHouse) — метрики с
  `idempotencyKey` (повтор не дублирует строку).

Правила Labeler (Go): из снапшота `stock/<branchId>/<sku>.json` берётся
первая доступная партия с `qty >= quantity`; если её нет —
`rejected/out_of_stock`; код маркировки обязан начинаться с `01`, нести
14-значный GTIN с верной контрольной цифрой и совпадать с GTIN препарата,
иначе `rejected/invalid_gtin`; `expiresOn < today` → `rejected/expired`.
Принятый рецепт пишется в `checked/<id>.json` и клеймится
`KV.Claim(rxcheck:<id>, 24h)`, поэтому повторная доставка не пересчитывает
решение.

Правила Dispenser (Python): для принятого рецепта зовёт
`Manufacturer.verifyBatch(sku, batchNo, markingCode, quantity)`. Мок
отклоняет партии `batchNo` с префиксом `FAKE` (`counterfeit`), иначе
`rebateCents = 25 × quantity` и `verifyNo = V-000N`. Страховое покрытие:
`coveredCents = (totalCents - rebateCents) × 60 // 100` при
`insuranceCovered`, иначе 0; `copayCents = totalCents - rebateCents -
coveredCents`. Этикетка CSV пишется только для выданного рецепта.

Правила Returner (Python): зовёт `Manufacturer.requestRma(...)`. Мок
отклоняет причину `opened` (`approved=false`, credit 0), остальные причины
(`sealed_damage`, `expired`, `adverse_event`) одобряет с
`creditCents = 60 × quantity` и `rmaNo = RMA-000N`. Акт возврата CSV
пишется в обоих случаях.

## API

| Метод | Путь | Роль | Назначение |
|---|---|---|---|
| GET | `/v1/ping` | — | health (Api, Labeler, Dispenser, Returner) |
| POST | `/v1/branches` | admin | филиал: код, имя, город |
| GET | `/v1/branches` | pharmacist/admin | список филиалов |
| GET | `/v1/branches/:branchId` | pharmacist/admin | карточка и счётчики филиала |
| POST | `/v1/drugs` | admin | препарат: SKU, GTIN, цена, покрытие |
| GET | `/v1/drugs` | pharmacist/admin | список препаратов |
| POST | `/v1/branches/:branchId/stock` | pharmacist | партия с кодом маркировки → S3-снапшот |
| POST | `/v1/prescriptions` | pharmacist | рецепт → S3 → очередь |
| GET | `/v1/prescriptions/:prescriptionId` | pharmacist/admin | рецепт и решение |
| GET | `/v1/prescriptions/:prescriptionId/label.csv` | pharmacist/admin | этикетка из S3 |
| POST | `/v1/prescriptions/:prescriptionId/returns` | pharmacist | возврат → S3 → очередь |
| GET | `/v1/returns/:returnId` | pharmacist/admin | возврат и решение RMA |
| GET | `/v1/returns/:returnId/act.csv` | pharmacist/admin | акт возврата из S3 |
| GET | `/v1/board` | admin | счётчики SQL, суммы и метрики ClickHouse |

## Запуск

```bash
arcod check .
arcod build --impl .
# внешний Manufacturer (в smoke поднимается сам)
node mocks/manufacturer.mjs 9096 &
arcod run --impl --port 8103 .   # Api 8103, Labeler 8104, Dispenser 8105, Returner 8106
./smoke.sh                        # сборка, запуск, HTTP-проверки, PASS
# остановка
arcod run --down --impl .
# или
docker compose -f .arcod/build/docker-compose.yml down -v
```

`smoke.sh` проверяет: аноним 401, роли (pharmacist не может registerBranch /
registerDrug / board, admin не может addStock / createPrescription /
requestReturn), дубликаты 400/400/409; 2 филиала, 4 препарата, 6 партий
(валидная, FAKE-партия, просроченная, битый GTIN); 7 рецептов: P1 covered
2×1200 — rebate 50, covered 1410, copay 940; P2 NOR 3×1200 — 75/2115/1410;
P3 not covered 4×900 — 100/0/3500; P4 out_of_stock; P5 expired; P6
counterfeit; P7 invalid_gtin; 3 выдачи, 4 отказа; этикетка CSV; 4 вызова
Manufacturer verifyBatch (rebate 225); возвраты: R1 sealed_damage → RMA-0001,
credit 120, партия возвращена (+2), P1 returned; R2 opened → rejected, P2
остаётся dispensed; повтор возврата 409; акт CSV обоих решений; 3 письма
Prescription dispensed, 4 rejected, 1 Return approved, 1 Return rejected;
Manufacturer stats rmaCalls 2, credit 120; счётчики CEN
2/1/4440/1410, NOR 1/0/1410/2115; борд
2/4/7/2/1/4/3/2/1/5850/3525/225/120/3/2. На компиляторе `381bb72`
(origin/main): `check` 0 ошибок (17 W012), `smoke.sh` PASS.

## Опыт использования Arc

* Три рантайма в одном модуле: Node `Api`, Go `Labeler`, Python
  `Dispenser` и `Returner`. Пять консьюмеров, включая два Python-сервиса с
  OLAP-метриками; межъязыковой адрес объектов S3 один (Node `objects/` +
  Go/Python) (#93).
* Go Labeler читает снапшоты Node (`prescriptions/`, `stock/`) через
  `BlobGet`, валидирует GS1 GTIN check digit в DataMatrix-коде вручную и
  клеймит рецепт `io.KV.Claim` — повторная доставка `prescription_entered`
  пропускается без повторного решения.
* Python Dispenser и Returner зовут внешний Manufacturer через `io.remote`
  из фоновых джобов на холодном старте (URL из bind `Manufacturer`), пишут
  CSV через `csv`/`StringIO` и `olapAppend` с `idempotencyKey` (#150,
  #143, #131).
* Node job'ы фенсят `Prescription` и `ReturnRequest` через
  `updateWhere {id, state:'pending'}`, списывают/возвращают `StockLot` с
  CAS по `qty`, обновляют снапшот остатков для следующего рецепта и шлют
  письма; повторная доставка не создаёт вторую `Dispense`-строку и не
  удваивает счётчики.
* `bool` в параметре операции и поле сущности (`insuranceCovered`), два
  SQL-сервиса не нужны — один SQL-писатель Node; `unique` по
  `StockLot.markingCode`, `Prescription.number`, `Dispense.prescriptionId`,
  `ReturnRequest.prescriptionId` дают 409 без ручных проверок гонок.
* `io.count`/`io.aggregate` по `Dispense`/`ReturnRequest` и
  `io.olapSelect` по `DispenseMetric`/`ReturnMetric` в `board` сходятся:
  3 выдачи, 2 возврата, 5850 copay, 3525 covered, 225 rebate, 120 credit,
  3 + 2 метрики.

### Чего не хватило (issue заведены ранее и уже закрыты)

| Пункт | Статус | Issue |
|---|---|---|
| Python-кит не нёс OLAP (A115, `io.olapAppend`) — Dispenser и Returner пишут `DispenseMetric`/`ReturnMetric` в ClickHouse | fixed, перепроверено на чистом `fdd75e5` и подтверждено 100 | #150 |
| Python-джоб не мог звать внешний HTTP на холодном старте (Errno 101/-2) — Dispenser зовёт `Manufacturer.verifyBatch`, Returner — `requestRma` через `io.remote` | fixed, перепроверено на чистом `fdd75e5` и подтверждено 100 | #143 |
| Compose не отдавал URL внешнего сервиса Python-консьюмеру — оба Python-сервиса получают `MANUFACTURER_URL` из bind `Manufacturer` | fixed, проверено здесь | #131 |
| Go-консьюмер не читал blob — Labeler читает `prescriptions/<id>.json` и `stock/<branch>/<sku>.json` | fixed, проверено здесь | #76 |
| Межъязыковой адрес S3-объекта (Node `objects/` vs Go/Python) — Node пишет `prescriptions/`/`stock/`/`returns/`, Go читает и пишет `checked/`, Python пишет `prepared/`/`labels/` и акты, Node отдаёт CSV | fixed, проверено здесь | #93 |

Все пять пробелов были найдены не в этом прогоне: соответствующие issue
заведены раньше, при ревизии примеров 068, 076, 083, 088, 094/096 (#93, #76,
#131, #143, #150), и к написанию 100 уже закрыты в `arcod`. Поэтому новых
issue нет — пример 100 лишь подтверждает, что закрытые возможности работают
в трёхъязычном сценарии.

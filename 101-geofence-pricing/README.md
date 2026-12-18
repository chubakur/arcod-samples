# 101 — Geofence pricing: геозоны, маршрутный консьюмер и тарифы

Диспетчерская служба доставляет посылки по зонам обслуживания. Администратор
заводит зоны полигонами WKT (граница хранится как `geometry`, пересечение зон
отвергается SQL-предикатом `intersects`), диспетчеры оформляют заказы с WKT-
точками забора и доставки и измеренным километражем. Node Api — дверь и
единственный писатель MySQL: находит зону точки через `contains`, пишет
снапшоты зон и заказов в S3 и публикует `order_placed`. Go Planner читает
снапшоты, заново проверяет точки полигонами, лимиты веса и километража,
клеймит заказ в Redis KV и публикует `order_planned`. Python Pricer зовёт
внешний RouteDesk за топливным коэффициентом и платой за проезд, считает тариф
(база, километры с коэффициентом веса, топливо, срочность, налог), пишет
CSV-счёт и строку `OrderMetric` в ClickHouse, публикует `order_priced`.
Node job `finalizeOrder` фенсит заказ `pending → priced/rejected`, создаёт
строку `Invoice`, обновляет счётчики зоны и шлёт письмо клиенту.

## Компоненты

```
 dispatcher ──POST /v1/orders──▶ Api (Node)
                                  │ ST_Contains(pickup/dropoff) → Zone
                                  │ orders/<id>.json, zones/<code>.json
                                  │ order_placed
                                  ▼
                           Planner (Go)
                                  │ читает orders/<id>.json и zones/*.json
                                  │ point-in-polygon, активность зоны, вес ≤ 50, км ≤ maxKm
                                  │ KV.Claim(plan:<orderId>)
                                  │ plans/<orderId>.json
                                  │ order_planned (approved / rejected)
                                  ▼
                           Pricer (Python)
                                  │ POST /v1/quote (RouteDesk, внешний HTTP)
                                  │ invoices/<id>.csv + priced/<id>.json
                                  │ OrderMetric → ClickHouse
                                  │ order_priced
                                  ▼
                           Api job finalizeOrder (Node)
                                  │ pending → priced/rejected (fence)
                                  │ Invoice + Zone counters + mail
                                  ▼
 MySQL (8, geometry) · Redis (cache+queue) · MinIO/S3 · Keycloak ·
 Mailpit · ClickHouse · RouteDesk (мок на хосте :9097)
```

### Компонент → provider

| Компонент | Язык | Provider / внешняя система | Где живёт |
|---|---|---|---|
| `Api` — зоны, заказы, MySQL, S3, письма | Node.js | `sql` → MySQL 8, `blob` → S3 (MinIO), `mail` → mailpit, `identity` → Keycloak, `olap` → ClickHouse, `queue` → Redis, `ids` | `service` |
| `Planner` — проверка полигонов и лимитов | Go | `queue` → Redis, `blob` → S3, `kv` → Redis | `service-planner` |
| `Pricer` — тариф, CSV, метрика | Python | `queue` → Redis, `blob` → S3, `olap` → ClickHouse, `RouteDesk` → HTTP | `service-pricer` |
| `RouteDesk` — топливо и плата за проезд | mock | `endpoint` → `http://localhost:9097` | `mocks/route-desk.mjs` |

В docker-compose семь внешних систем: **MySQL**, **Redis** (KV и очередь),
**MinIO/S3**, **Keycloak**, **Mailpit**, **ClickHouse** и мок **RouteDesk**
(хост-процесс, как и остальные внешние HTTP-моки в этом репозитории).

## Модель и тариф

- `Zone`: `code`, `name`, `boundary: geometry` (WKT `POLYGON`),
  `baseCents`, `perKmCents`, `surgePermille`, `taxPermille`, `maxKm`,
  `active`, счётчики `orders`, `revenueCents`, `taxCents`. Зоны не должны
  пересекаться: `ST_Intersects` при регистрации отвечает 409.
- `Order`: `number`, `customerEmail`, `pickup/dropoff: geometry`, зоны,
  `distanceKm`, `weightKg`, `express`, `state` (`pending` / `priced` /
  `rejected`), `reason`, суммы и ключи S3.
- `Invoice`: строка по priced-заказу (уникальна по `orderId`), `csvKey`.
- `OrderMetric`: `orderId`, `zoneCode`, `distanceKm`, `totalCents`,
  `state`, `recordedAt` — пишет Python Pricer с `idempotencyKey`.

Расчёт Pricer (целочисленно, округление половин вверх):

- вес ≤ 5 кг → 1000, ≤ 20 кг → 1250, иначе 1500 промилле;
- `distanceCents = distanceKm * perKmCents * weightFactor / 1000`;
- `fuelCents = (base + distance) * fuelPermille / 1000` (от RouteDesk);
- `surgeCents = (base + distance) * surgePermille / 1000` только для `express`;
- `tollCents` — от RouteDesk по зоне назначения;
- `taxCents = subtotal * taxPermille / 1000`, `totalCents = subtotal + taxCents`.

## API

| Метод | Путь | Роль | Что делает |
|---|---|---|---|
| POST | `/v1/zones` | admin | зона: code, name, boundary WKT POLYGON, тарифы, maxKm; 409 на дубль/пересечение |
| GET | `/v1/zones` | dispatcher, admin | список зон |
| GET | `/v1/zones/:code` | dispatcher, admin | зона по коду |
| POST | `/v1/zones/:zoneId/close` | admin | закрыть зону (200, `active=false`, снапшот обновлён) |
| POST | `/v1/orders` | dispatcher | заказ: number ORD-NNNN, email, WKT pickup/dropoff, distanceKm, weightKg, express |
| GET | `/v1/orders/:orderId` | dispatcher, admin | заказ |
| GET | `/v1/orders/:orderId/invoice.csv` | dispatcher, admin | CSV-счёт priced-заказа, 404 у rejected |
| GET | `/v1/board` | admin | счётчики SQL и ClickHouse |
| GET | `/v1/ping` | public | health (у каждого сервиса свой порт) |

Ошибки: `400 Invalid` (WKT/координаты/тарифы/нет зоны для точки),
`401 Unauthorized`, `403 Forbidden`, `404 NotFound`, `409 Conflict`
(дубль кода/номера, пересечение зон, заказ в закрытую зону).

## Запуск

```bash
# 1. внешний RouteDesk (порт 9097)
node mocks/route-desk.mjs 9097 &

# 2. проверка, сборка, запуск
arcod check
arcod build --impl
arcod run --impl --port 8113

# 3. end-to-end проверки
./smoke.sh
```

Остановка: `arcod run --down --impl` или `docker compose -f .arcod/build/docker-compose.yml down -v`.

## Опыт использования Arc

- `geometry` как поле записи работает в MySQL 8 без ручных преобразований:
  `where { boundary: { contains: "POINT (31 51)" } }` даёт `ST_Contains`,
  `intersects` — `ST_Intersects`. Точка на границе не «внутри» (как в
  PostGIS), поэтому заказ с точкой ровно на ребре зоны отвечает 400 — это
  ожидаемое поведение, а не ошибка.
- Ошибка валидации WKT приходит 400 с полем до входа в тело операции;
  незамкнутое кольцо `POLYGON ((...))` отклоняется компилятором/рантаймом.
- Python-кит зовёт внешний сервис через `io.remote` и пишет OLAP через
  `io.olapAppend`; CSV собирается штатным `csv` в `StringIO`.
- Go-кит делает `KV.Claim`/`Release`, `BlobGet`/`BlobPut`,
  `QueuePublish`; geometry-предикатов в Go-ките нет, поэтому Planner проверяет
  точки разбором WKT и лучом в собственном теле (как в 041-delivery-zones).
  Это не пробел: SQL-предикат живёт в `store`, а Go-сервис в этой системе не
  владеет SQL-соединением.
- Мультиязычный модуль (Node + Go + Python) прошёл `arcod check` с 0 ошибок и
  поднялся в compose без ручных правок; оба консьюмера стартуют на `ping`.
- `index` на строковом поле в MySQL-модели генерирует `KEY (state)` по
  столбцу `TEXT` и валит миграцию 1170 (#151); `unique` на строке при этом
  корректно даёт `VARCHAR(191)`. В примере индексы по `Order.state` и
  `Order.dropoffZone` убраны, остальные счётчики читают таблицу без них.

## Чего не хватило

| Пункт | Issue |
|---|---|
| MySQL: `index` на строковом поле рендерится как `KEY` по `TEXT` — миграция падает с 1170; пришлось убрать `index Order.state` и `index Order.dropoffZone` | [#151](https://github.com/chubakur/arcod/issues/151) |

## Проверки smoke.sh

1. Авторизация Keycloak (dispatcher/admin), роли и 401/403.
2. Зоны: валидация WKT, дубль кода, пересечение зон (409), список/чтение.
3. Заказы: точка вне зон и на границе — 400, дубль номера — 409, валидация полей.
4. Цепочка `order_placed → Planner → order_planned → Pricer → order_priced →
   finalizeOrder`: два priced-заказа с точными суммами и два rejected
   (`too_far`, `too_heavy`).
5. CSV-счёт, письма Mailpit, статистика RouteDesk, счётчики зон, `closeZone`
   и заказ в закрытую зону (409), борд SQL + ClickHouse. В конце `PASS`.

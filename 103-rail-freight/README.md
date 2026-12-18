# 103 — Rail freight: заявки на вагоны, лимиты пути, внешний перевозчик и счета

Железнодорожный диспетчерский сервис. Администратор публикует маршруты
(станции, км, допустимый тип вагона, лимит вагонов в заявке и тонн на вагон)
и регистрирует парк вагонов. Отправитель создаёт заявку на перевозку груза:
маршрут, тип вагона, число вагонов, тонны на вагон и дату отправки. Node Api —
дверь и единственный писатель MySQL: проверяет заявку, пишет снапшоты заявки и
маршрута в S3, увеличивает счётчик заявок маршрута и публикует
`wagon_requested`. Go Allocator читает снапшоты маршрута и парка, заново
проверяет лимиты пути, клеймит свободные вагоны в Redis KV по дате и публикует
`wagons_allocated`. Python CarrierDesk зовёт внешнего перевозчика RailCarrier
за тарифом на вагон и надбавкой, считает провоз, надбавку и НДС, пишет CSV
накладной и строку ShipmentMetric в ClickHouse, публикует `freight_priced`.
Node job issueInvoice фенсит заявку pending -> invoiced/rejected, создаёт
строку Invoice, обновляет счётчики маршрута и вагонов и шлёт письмо
отправителю.

## Компоненты

~~~
 shipper ──POST /v1/freight──▶ Api (Node)
                               │ find Route(code), freight/<id>.json,
                               │ Route.requests +1, FreightRequest pending
                               │ wagon_requested
                               ▼
                        Allocator (Go)
                               │ routes/<code>.json + fleet.json
                               │ лимиты маршрута, KV.Claim wagon:<no>:<date>
                               │ allocations/<id>.json
                               │ wagons_allocated (allocated / rejected)
                               ▼
                        CarrierDesk (Python)
                               │ POST /v1/tariff (RailCarrier, внешний HTTP)
                               │ waybills/<id>.csv + pricing/<id>.json
                               │ ShipmentMetric → ClickHouse
                               │ freight_priced
                               ▼
                        Api job issueInvoice (Node)
                               │ pending -> invoiced/rejected (fence)
                               │ Invoice + Route/Wagon counters + mail
                               ▼
 MySQL · Redis (cache+queue) · S3 · Keycloak · Mailpit ·
 ClickHouse · RailCarrier (мок на хосте :9099)
~~~

### Компонент → provider

| Компонент | Язык | Provider / внешняя система | Где живёт |
|---|---|---|---|
| Api — маршруты, вагоны, заявки, MySQL, S3, письма | Node.js | sql → MySQL 8, blob → S3 (moto), mail → mailpit, identity → Keycloak, olap → ClickHouse, queue → Redis, ids | service |
| Allocator — лимиты пути, парк, клейм вагонов | Go | queue → Redis, blob → S3, kv → Redis | service-allocator |
| CarrierDesk — тариф, НДС, CSV-накладная, метрика | Python | queue → Redis, blob → S3, olap → ClickHouse, RailCarrier → HTTP | service-carrier-desk |
| RailCarrier — тариф на вагон и надбавка | mock | endpoint → http://localhost:9099 | mocks/railcarrier.mjs |

В docker-compose семь внешних систем: **MySQL**, **Redis** (KV и очередь),
**S3** (moto), **Keycloak**, **Mailpit**, **ClickHouse** и мок **RailCarrier**
(хост-процесс, как и остальные внешние HTTP-моки в этом репозитории).

## Модель и расчёт

- Route: code (RT-NNN), originStation, destinationStation, distanceKm,
  allowedWagonType (boxcar / hopper / tank / platform), maxWagons,
  maxTonsPerWagon, active, счётчики requests, invoiced, shippedTons,
  billedCents.
- Wagon: wagonNo (WGN-NNNN), wagonType, capacityTons, active, trips.
- FreightRequest: number (WR-NNNN), shipperEmail, shipperName, cargo,
  routeCode, wagonType, wagons, weightTons, requestedDate, станции и км из
  маршрута, state (pending / invoiced / rejected), reason, ключи S3,
  waybillNo, rateNo, wagonSummary, суммы.
- Invoice: строка по invoiced-заявке (уникальна по requestId), number
  INV-WR-NNNN, суммы, waybillNo, rateNo, csvKey.
- ShipmentMetric: requestId, routeCode, wagonType, wagons, weightTons,
  distanceKm, tonsKm, суммы, state, recordedAt — пишет Python CarrierDesk с
  idempotencyKey `price:<requestId>`.

Route.requests увеличивается при создании заявки (включая отклонённые
потребителем); invoiced, shippedTons и billedCents — в issueInvoice. Wagon.trips
увеличивается на 1 за каждый выделенный вагон при выставлении счёта.

Go Allocator отклоняет заявку с причиной: route_missing, route_inactive,
wagon_type_not_allowed, wagon_count_limit (вагонов больше лимита маршрута),
weight_limit (тонн на вагон больше лимита маршрута), fleet_missing,
not_enough_wagons (свободных вагонов нужного типа и грузоподъёмности меньше
запрошенного; уже взятые клеймы освобождаются). Клейм вагона —
`wagon:<wagonNo>:<requestedDate>` в Redis KV на 48 часов, поэтому один и тот
же вагон нельзя выделить дважды на одну дату.

Расчёт CarrierDesk (целочисленно, округление половин вверх):

- ставка за вагон-км от RailCarrier: boxcar 100, hopper 120, tank 160,
  platform 110; perWagonCents = distanceKm * rate;
- freightCents = perWagonCents * wagons;
- surchargeCents = freightCents * surchargeBps / 10000 (400 bps; для tank —
  800 bps);
- vatCents = (freightCents + surchargeCents) * 200 / 1000 (20%);
- totalCents = freight + surcharge + vat.

## API

| Метод | Путь | Роль | Что делает |
|---|---|---|---|
| POST | /v1/routes | admin | маршрут: code, станции, км, тип вагона, лимиты; 409 на дубль |
| POST | /v1/routes/:routeId/retire | admin | вывести маршрут (200, active=false, снапшот обновлён) |
| POST | /v1/wagons | admin | вагон: wagonNo, wagonType, capacityTons; 409 на дубль |
| GET | /v1/routes | shipper, admin | список маршрутов |
| GET | /v1/routes/:code | shipper, admin | маршрут по коду |
| GET | /v1/wagons | shipper, admin | список вагонов |
| POST | /v1/freight | shipper | заявка: number WR-NNNN, email, имя, груз, маршрут, тип вагона, вагоны, тонны, дата |
| GET | /v1/freight/:requestId | shipper, admin | заявка |
| GET | /v1/freight/:requestId/waybill.csv | shipper, admin | CSV-накладная invoiced-заявки, 404 у rejected |
| GET | /v1/board | admin | счётчики SQL и ClickHouse |
| GET | /v1/ping | public | health (у каждого сервиса свой порт) |

Ошибки: 400 Invalid (валидация, неизвестный маршрут), 401 Unauthorized,
403 Forbidden, 404 NotFound, 409 Conflict (дубль кода/номера, повторный
retire, заявка на выведенный маршрут).

## Запуск

```bash
# 1. внешний RailCarrier (порт 9099)
node mocks/railcarrier.mjs 9099 &

# 2. проверка, сборка, запуск
arcod check
arcod build --impl
arcod run --impl --port 8119

# 3. end-to-end проверки
./smoke.sh
```

Остановка: arcod run --down --impl или
docker compose -f .arcod/build/docker-compose.yml down -v.

## Опыт использования Arc

- Модель «маршрут → парк вагонов → заявка → счёт» укладывается в один
  .arc-файл без ручного SQL: четыре таблицы, четыре уникальных ключа (код
  маршрута, номер вагона, номер заявки, requestId счёта) описываются
  декларативно.
- Go Allocator читает снапшоты маршрута и парка через io.BlobGet, проверяет
  тип вагона, лимиты вагонов и тонн и клеймит каждый подходящий вагон через
  io.KV.Claim с TTL 48 часов; при нехватке вагонов уже взятые клеймы
  освобождаются через io.KV.Release, а отклонение всё равно уходит в
  `wagons_allocated`.
- Python CarrierDesk зовёт внешний HTTP-сервис через io.remote, собирает CSV
  накладной штатным csv.writer и пишет ShipmentMetric в ClickHouse через
  olapAppend с idempotencyKey.
- Node job issueInvoice с updateWhere по { id, state: 'pending' } гарантирует
  ровно одну строку Invoice, один инкремент счётчиков маршрута, один инкремент
  trips каждого выделенного вагона и одно письмо при повторной доставке.
- arcod check — 0 ошибок (13 W012), smoke.sh — PASS: 3 маршрута (2 активных),
  8 вагонов, 5 заявок (2 invoiced: 419328 и 684288 центов; 3 rejected:
  weight_limit, not_enough_wagons, wagon_type_not_allowed), 2 счёта,
  1103616 центов суммарно, 5 строк ShipmentMetric, 2 обращения к RailCarrier.
- Открытых пробелов, мешавших сборке или прогону, не выявлено: все нужные
  типы, эффекты, генераторы и провайдеры уже есть в Arcod.

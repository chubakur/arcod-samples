# 091 — Аукцион радиочастот

Дом радиочастотного спектра: регулятор открывает аукцион и выставляет блоки
частот, лицензированные операторы подают заявки с полосой передатчика и ценой.
При закрытии Node замораживает лоты, заявки и реестр действующих станций в S3;
Go-гард отбрасывает заявки вне блока, пересекающиеся со станцией-инкумбентом и
конфликтующие между собой; Python считает клиринговую цену второй цены
(Vickrey) с резервом и пишет награды JSON + CSV; Node записывает лицензии в
SQL, регистрирует их в национальном реестре, шлёт письма победителям и пишет
строки в ClickHouse.

## Компоненты

```
  POST /v1/auctions, /lots, /bids
 regulator/bidder ──────────────────────┐
                                        v
                                  ┌──────────┐   auctions/<id>/snapshot.json
                                  │ Api      │─────────────────────────────> ┌─────────┐
                                  │ (Node)   │  lot/bid/auction/license SQL   │  MinIO  │
                                  └────┬─────┘  <────────────────────────────│   S3    │
                                       │ auction_close_requested             └────┬────┘
                                       v                                           │
                                  ┌──────────┐  читает snapshot, пишет checked     │
                                  │ Guard    │<───────────────────────────────────┘
                                  │  (Go)    │  checked/<id>.json
                                  └────┬─────┘───────────────> S3
                                       │ auction_checked
                                       v
                                  ┌──────────┐  читает checked, пишет clearing
                                  │ Pricer   │<────────────── S3
                                  │ (Python) │  clearing/<id>.json + .csv
                                  └────┬─────┘───────────────> S3
                                       │ auction_priced
                                       v
                                  ┌──────────┐  SQL: auctions, lots, bids,
                                  │ Api      │  licenses; OLAP: AuctionMetric
                                  │ (Node)   │──> PostgreSQL / ClickHouse
                                  └──┬───┬───┘
                         RadioRegistry.register  mail.send
                                     v          v
                              ┌────────────┐  ┌─────────┐
                              │ registry   │  │ Mailpit │
                              │ mock :9095 │  └─────────┘
                              └────────────┘
```

* **Api (Node)** — дверь и единственный писатель SQL: аукционы, лоты, заявки,
  лицензии. При закрытии спрашивает национальный реестр об инкумбентах
  региона, кладёт снимок в S3 и публикует `auction_close_requested`.
  Потребитель `auction_priced` записывает лицензии, регистрирует их в
  реестре, рассылает письма, обновляет лоты и пишет метрики ClickHouse.
* **Guard (Go)** — консьюмер `auction_close_requested`. Читает снимок из S3,
  проверяет, что полоса заявки лежит в блоке (half-open `[center-bw/2,
  +bw)`), не пересекается с полосами станций-инкумбентов и не конфликтует с
  более сильной заявкой на тот же блок; пишет `checked/<id>.json` и
  публикует `auction_checked`.
* **Pricer (Python)** — консьюмер `auction_checked`. Для каждого лота берёт
  самую высокую валидную заявку; победитель платит
  `max(reserveCents, вторая валидная ставка)`, а если она одна — резерв.
  Срок лицензии 5 лет, годовая ставка — `clearing / 5` нацело. Пишет
  `clearing/<id>.json` и `clearing/<id>.csv`.

## API

| Метод | Путь | Кто | Что |
|---|---|---|---|
| GET | `/v1/ping` | все | healthz |
| POST | `/v1/auctions` | regulator | открыть аукцион: `title`, `region`, `closesAt` |
| POST | `/v1/auctions/:auctionId/lots` | regulator | добавить блок: `blockCode`, `lowMhz`, `highMhz`, `reserveCents` |
| POST | `/v1/lots/:lotId/bids` | bidder | заявка: `centerMhz`, `bandwidthMhz`, `amountCents` (не ниже резерва, полоса внутри блока) |
| POST | `/v1/auctions/:auctionId/close` | regulator | закрыть: снимок в S3 и старт Guard |
| GET | `/v1/auctions/:auctionId` | regulator, bidder, auditor | карточка и счётчики лотов/заявок |
| GET | `/v1/auctions/:auctionId/clearing.csv` | regulator, auditor | CSV клиринга из S3 (написан Python) |
| GET | `/v1/board` | regulator, auditor | аукционы/лоты/заявки/лицензии/сумма/метрики |

Одна заявка на лот от одного оператора (уникальность `Bid.(lotId, bidder)`,
повтор — 409). Заявка с ценой ниже резерва или полосой вне блока — 400.
Пересечение с инкумбентом и взаимные помехи не отклоняются на входе: это
решение гарда при закрытии, оно видно в `checked/<id>.json`.

## Запуск

```bash
# компилятор: свежий checkout chubakur/arcod
node /path/to/arcod/bin/arcod.mjs check .
node /path/to/arcod/bin/arcod.mjs build --impl .
cp compose.override.yml .arcod/build/docker-compose.override.yml
node /path/to/arcod/bin/arcod.mjs run --impl --port 8090 .
# Api 8090, Guard 8091, Pricer 8092, registry mock 9095
ARCOD_JS=/path/to/arcod/bin/arcod.mjs ./smoke.sh
node /path/to/arcod/bin/arcod.mjs run --down --impl .
```

Пользователи Keycloak: `reg1/reg1` (regulator), `bid1/bid1`, `bid2/bid2`
(bidder), `aud1/aud1` (auditor). Мок реестра отдаёт инкумбента региона
`north`: станция `NORD-1` занимает 475–477 МГц.

Smoke поднимает семь систем, проверяет границы ролей, отказы 400/409, три лота
(два победителя и один нераспроданный), Vickrey-клиринг: лот `470-476`
уходит `bid1` по резерву 100000 (вторая заявка `bid2` дисквалифицирована
инкумбентом), лот `476-482` — `bid2` по второй цене 90000, лот `490-496`
остаётся `unsold`. Итог: 2 лицензии, 190000 ¢, 2 метрики ClickHouse, 2 записи
в реестре, 2 письма; CSV из Python читается через Node.

### Компонент → provider

| Компонент | Provider |
|---|---|
| Api | `sql` → PostgreSQL, `queue` → Redis, `blob` → MinIO/S3, `mail` → Mailpit, `identity` → Keycloak, `olap` → ClickHouse, `ids` → local, `endpoint` → RadioRegistry |
| Guard | `queue` → Redis, `blob` → MinIO/S3 |
| Pricer | `queue` → Redis, `blob` → MinIO/S3 |
| registry (mock) | отдельный контейнер из `compose.override.yml`, имя `registry:9095` |

Внешние системы в compose: PostgreSQL, Redis (queue), MinIO/S3, Keycloak,
Mailpit, ClickHouse и мок национального реестра — семь.

## Опыт использования Arc

Что получилось:

* `arcod check` — 0 ошибок (10 W012: у операций нет `examples`);
  `build --impl` собрал три рантайма из одного модуля.
* Межъязыковой S3 работает без префиксных обходов: Node пишет
  `auctions/<id>/snapshot.json`, Go читает и пишет
  `checked/<id>.json`, Python читает его и пишет
  `clearing/<id>.json` + `.csv`, Node читает CSV через `files.getBytes`.
* Очередь между рантаймами: Node → Go → Python → Node, поля сообщений
  объявлены в job-параметрах и совпадают (W057 не возникает).
* Go использует `encoding/json` и структуры с тегами, внешний сервис
  `RadioRegistry` объявлен как `external service` с record-параметрами и
  вызывается из Node через `io.remote`.
* `compose.override.yml` переживает `arcod build` и подключается вторым
  `-f`; мок реестра — контейнер в сети проекта, Node ходит на
  `http://registry:9095`, без `host.docker.internal`.
* Роли Keycloak, `io.actor().email`, `io.mailSend`, `io.aggregate`,
  `io.olapAppend`/`olapSelect`, `io.remote` — работают в заявленных
  сигнатурах.

Чего не хватило (и что обошли):

1. **Go: сигнатура тела операции — теперь три аргумента.**
   Сгенерированный `main.go` (B305 slice 1) вызывает `opX(io, in, nil)`,
   то есть тело должно принимать `actor *arcodio.Actor` третьим параметром.
   `arcod check` с двухаргументным телом даёт 0 ошибок, `build --impl`
   завершается успешно, а Docker-сборка guard падает с `too many arguments in
   call to opValidate`. Сигнатуру пришлось исправить вручную. —
   [#149](https://github.com/chubakur/arcod/issues/149).
2. **Compose: оверрайд не берётся из корня модуля.** `arcod build --impl`
   не копирует `compose.override.yml` в `.arcod/build/docker-compose.override.yml`;
   smoke делает `cp` руками. —
   [#147](https://github.com/chubakur/arcod/issues/147).
3. **Почта — один адресат.** Два победителя — два отдельных письма,
   `mail.to` не принимает список/cc. —
   [#139](https://github.com/chubakur/arcod/issues/139).
4. **OLAP append без ключа идемпотентности.** `finalizeAuction` защищён
   состоянием аукциона и проверкой `License`, но падение между
   `olapAppend` и `update Auction` на ретрае даст дубль `AuctionMetric`. —
   [#118](https://github.com/chubakur/arcod/issues/118).

Ограничения примера: клиринг считается один раз на аукцион (повторное закрытие
— 409); взаимные помехи разрешаются в пользу более дорогой заявки; реестр-мок
хранит выданные лицензии в памяти; аукцион не проверяет `closesAt` по часам —
закрывает регулятор операцией.

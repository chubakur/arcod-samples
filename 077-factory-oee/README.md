# 077 — Factory OEE

Производственный контур: заказы на работу, прогоны станков, пачки счётчиков из
цеха, статистический контроль качества (SPC) и rollup OEE в OLAP. Это не
«сервис + kv»: **семь внешних систем**, три рантайма (Node + Go + Python) и
**три фоновых консьюмера**.

## Компоненты

```
                       ┌──────────────────────────────────────────────┐
  client ────────────► │ Api (Node)                                   │
                       │ machines, work orders, runs, batches,        │
                       │ inspections, OEE rollup, mail                 │
                       │ Postgres · Redis · S3 · ClickHouse · Keycloak│
                       └───┬───────────────▲───────────────▲──────────┘
      batch_uploaded       │               │ batch_screened│ inspection_scored
                           ▼               │               │
                 ┌──────────────────┐      │      ┌────────┴─────────┐
                 │ Edge (Go)        │──────┘      │ Quality (Python) │
                 │ reads NDJSON     │             │ reads samples,   │
                 │ from S3, counts  │             │ Cp/Cpk, report   │
                 │ deltas, downtime │             │ to S3, counter   │
                 │ S3 · Redis       │             │ S3 · Redis · kv  │
                 └──────────────────┘             └──────────────────┘
                           │
                           │ oee_requested
                           ▼
                 ┌──────────────────┐   HTTP   ┌──────────────────┐
                 │ Api.loadOee      │─────────►│ ERP material mock │
                 │ Postgres → CH    │          │ :9098             │
                 └──────────────────┘          └──────────────────┘
```

### Компонент → provider

| Компонент | Что делает | Provider |
|---|---|---|
| `Api` (Node) | дверь и единственный SQL-писатель: станки, заказы, прогоны, пачки, инспекции, OEE; письма | `sql` → postgres, `queue` → redis, `blob` → s3, `olap` → clickhouse, `identity` → keycloak, `mail` → mailpit, `ids` → local, `Erp` → endpoint |
| `Edge` (Go) | читает NDJSON пачки из S3, считает положительные дельты счётчика, простои и аномалии, публикует сводку | `blob` → s3, `queue` → redis |
| `Quality` (Python) | читает выборку из S3, считает mean/stdev/Cp/Cpk, пишет отчёт в S3, двигает счётчик | `blob` → s3, `queue` → redis, `kv` → redis |
| Postgres | станки, заказы, прогоны, простои, пачки, инспекции | контейнер `db` |
| Redis | очереди `batch_uploaded`, `batch_screened`, `inspection_recorded`, `inspection_scored`, `oee_requested`; счётчик качества | контейнер `queue` |
| MinIO/S3 | пачки счётчиков, выборки, отчёты качества | контейнер `s3` |
| ClickHouse | строки `OeeEvent`, из которых считается OEE за период | контейнер `olap` |
| Keycloak | пользователь `ann` и email владельца | контейнер `idp` |
| Mailpit | письма о пачке и результате инспекции | контейнер `mailpit` |
| ERP material mock | резервирует материал под заказ, отдаёт `MAT-…` | host-мок на `9098` |

Внешних систем — **7**: PostgreSQL, Redis, S3, ClickHouse, Keycloak, Mailpit и
ERP-мок. Плюс локальные `ids`.

## Как устроен поток

1. `POST /v1/machines` создаёт станок; повтор кода — `409`.
2. `POST /v1/work-orders` сначала зовёт ERP-мок `issueMaterial`; отказ или
   5xx — объявленный `Unavailable`, строка заказа не появляется. Успех
   сохраняет `materialReservation`.
3. `POST /v1/runs` открывает прогон смены; `POST /v1/runs/:id/downtime`
   добавляет ручной простой и сразу увеличивает `downtimeSeconds`.
4. `POST /v1/runs/:id/batches` кладёт NDJSON в S3 и публикует только указатель
   `batch_uploaded`. Go-`Edge.screen` читает объект, суммирует дельты,
   засчитывает интервалы вне `run` в простой, считает аномалии (отрицательная
   дельта, битый JSON, кривой timestamp) и публикует `batch_screened`.
   Node-`finalizeBatch` пишет итог в `Run` и отправляет письмо.
5. `POST /v1/runs/:id/inspections` кладёт выборку в S3 и публикует
   `inspection_recorded`. Python-`Quality.score` читает объект, считает
   Cp/Cpk, пишет `quality/<id>.json`, двигает `inspections:scored` в Redis и
   публикует `inspection_scored`. Node-`closeInspection` закрывает строку
   инспекции и шлёт письмо.
6. `POST /v1/runs/:id/complete` фиксирует `goodQty`/`scrapQty`.
7. `POST /v1/oee/rebuild` публикует `oee_requested`; Node-`loadOee` листает
   завершённые прогоны keyset-курсором, считает availability × performance ×
   quality и добавляет строку `OeeEvent` в ClickHouse, затем помечает прогон
   `oeeLoaded`. `GET /v1/oee?period=YYYY-MM` агрегирует строки из ClickHouse.
   Повторный rebuild не удваивает rollup.

## API

| Метод | Путь | Что |
|---|---|---|
| `GET` | `/v1/ping` | health без авторизации |
| `POST` | `/v1/machines` | создать станок; 201, дубль кода — 409 |
| `POST` | `/v1/work-orders` | заказ + резерв материала в ERP; 201 |
| `POST` | `/v1/runs` | открыть прогон; 201 |
| `POST` | `/v1/runs/:runId/downtime` | ручной простой; 201 |
| `POST` | `/v1/runs/:runId/batches` | пачка NDJSON в S3 + очередь; 202 |
| `POST` | `/v1/runs/:runId/inspections` | выборка в S3 + очередь; 202 |
| `POST` | `/v1/runs/:runId/complete` | закрыть прогон; 200 |
| `GET` | `/v1/runs/:runId` | прогон: фаза, good/scrap, простой |
| `GET` | `/v1/inspections/:inspectionId` | инспекция: Cp/Cpk, вердикт, ключ отчёта |
| `GET` | `/v1/oee?period=YYYY-MM` | OEE из ClickHouse |
| `POST` | `/v1/oee/rebuild` | пересчитать rollup; 202 |
| `GET` | `:8098/v1/stats` | счётчик оценённых инспекций (Python) |

Все операции `Api`, кроме `ping`, требуют `Authorization: Bearer <token>`;
владелец и email берутся из `io.actor()`.

## Запуск

```bash
cd 077-factory-oee
arcod check
arcod build --impl --port 8096
node mocks/erp.mjs 9098 &          # ERP-мок должен быть доступен до заказа
arcod run --impl --port 8096
# Api :8096, Edge :8097, Quality :8098
```

Остановка:

```bash
arcod run --down --impl
# или
docker compose -f .arcod/build/docker-compose.yml down -v
```

Smoke сам поднимает ERP-мок и чистый стек, прогоняет сценарии и всё гасит:

```bash
./smoke.sh
```

Ожидаемый хвост:

```
== quality samples
== quality counter
== complete and OEE
== rebuild is idempotent
== PASS
```

## Опыт использования Arc

**Что сработало хорошо**

* Три рантайма в одном модуле: Node-дверь и SQL, Go-разбор пачки из S3,
  Python-статистика. Один Redis и один S3 без ручной склейки.
* Указатель вместо тела в очереди: пачка едет в S3, сообщение несёт только
  ключ. Go читает объект тем же `BlobGet`, что и Node, — межъязыкового
  расхождения ключей нет.
* `io.actor()` отдаёт email (#94), поэтому письма уходят владельцу без
  `ownerEmail` в теле запроса.
* `updateWhere` с предусловием и `unique` на коде станка дают 409 без ручной
  проверки гонки; `io.find` с `cursor` листает все прогоны, а не первые 200.
* Python-счётчик `io.counter` и его чтение в `stats` переживают рестарт;
  смешанный `sql + kv` Python больше не нужен, потому что качество живёт на
  S3 + Redis.

**Чего не хватило**

* **`olap.appendMany` нет (#109).** Rollup пишет по строке за вызов; на 200
  прогонах это 200 HTTP-запросов к ClickHouse. Цикл оставлен явно, стоимость
  описана здесь.
* **У append в OLAP нет ключа идемпотентности (#118).** Между `analytics.append`
  и `store.update(Run, {oeeLoaded:true})` нет общей транзакции: падение в этом
  окне и повтор задания добавят вторую строку, и OEE посчитается дважды.
  Smoke проверяет только успешный повтор, окно падения не воспроизводит.
* **Python + SQL (#110).** Второй SQL-сервис в той же базе ломает миграции,
  поэтому Python не пишет `Inspection`, а отдаёт отчёт через S3. Это осознанный
  обход, а не архитектурный выбор.
* **Нет транзакции через две системы.** Даже с ключом в OLAP согласованность
  «строка в ClickHouse + флаг в Postgres» остаётся сагой; хука терминального
  исхода у job нет (ср. #80).
* **15 W012.** У всех операций нет `examples`; `check` чист, но примеры
  пришлось бы писать отдельно.

## Проверки

* `arcod check` — **0 ошибок**, 15 W012 (у операций нет примеров).
* `./smoke.sh` — **PASS**: 3 рантайма, 7 систем, 3 консьюмера; 39 good,
  130 s простоя, Cp/Cpk `capable`, OEE > 0, повторный rebuild не удваивает
  rollup.

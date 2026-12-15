# 094 — Очередь техприсоединения к сети

Очередь технологического присоединения генераторов к распределительной сети.
Заявитель (солнечная, ветровая, накопитель, газовая станция) подаёт заявку на
фидер. Node фиксирует снимок сети в S3 и ставит заявку в очередь. Go
CapacityChecker читает снимок, вычитает уже зарезервированную мощность,
проверяет свободный остаток фидера и совместимость ветра с напряжением, пишет
вердикт в S3 и публикует `capacity_checked`. Node отклоняет непроходную заявку
письмом или переводит её в `capacity_ok`. Инженер открывает кластерное
исследование по подстанции; Python ClusterStudy читает снимок кластера, считает
стоимость сетевых усилений (база + за МВт) и распределяет её между участниками
пропорционально МВт методом наибольших остатков, пишет JSON и CSV. Node
финализирует: один вызов ISO-мока на исследование, обновление заявок, письма
заявителям и строка `GridMetric` в ClickHouse.

## Компоненты

```
  POST /v1/feeders, /applications, /studies
 applicant / engineer ─────────────────┐
                                       v
                                 ┌──────────┐   grid/<appId>.json
                                 │ Api      │──────────────────────────> ┌─────────┐
                                 │ (Node)   │  feeders/applications/studies │  MinIO  │
                                 └────┬─────┘  studies/<id>/cluster.json  │   S3    │
                                      │ application_queued                 └────┬────┘
                                      v                                          │
                                 ┌──────────┐  читает grid snapshot, пишет       │
                                 │Capacity  │<─────────────────────────────────┘
                                 │Checker   │  capacity/<appId>.json -> S3
                                 │  (Go)    │───────────────> S3
                                 └────┬─────┘
                                      │ capacity_checked
                                      v
                                 ┌──────────┐  store.update Application,
                                 │ Api job  │  mail rejected -> Mailpit
                                 │ applyCap │
                                 └──────────┘
  POST /v1/studies (engineer) -> Api: capacity_ok -> studying, cluster_ready
                                      │
                                      v
                                 ┌──────────┐  читает cluster.json
                                 │Cluster   │<──────────── S3
                                 │Study(Py) │  studies/<id>/result.json + .csv
                                 └────┬─────┘───────────────> S3
                                      │ study_done
                                      v
                                 ┌──────────┐  ISO.approve, mail, GridMetric
                                 │ Api job  │──> ISO mock :9097 / PostgreSQL / ClickHouse
                                 │finalize  │
                                 └──────────┘
```

* **Api (Node)** — дверь и единственный писатель SQL: `Feeder`,
  `Application`, `Study`; снимки и отчёты в S3. Job `applyCapacity` ставит
  `capacity_ok` или `rejected` (с письмом); job `finalizeStudy` зовёт ISO,
  обновляет заявки, рассылает письма и пишет `GridMetric` (с
  `idempotencyKey`).
* **CapacityChecker (Go)** — консьюмер `application_queued`. Считает
  `headroom = capacityMw - loadMw`, `remaining = headroom - existingMw`;
  отказ: `insufficient_headroom` (запрос больше остатка) и
  `voltage_below_wind_requirement` (ветер на фидере < 110 кВ). Пишет
  `capacity/<id>.json`, публикует `capacity_checked` с флагом 1/0.
* **ClusterStudy (Python)** — консьюмер `cluster_ready`. Стоимость
  `100000 + 40000 * totalMw` центов; доли по МВт, дробные остатки центов
  раздаются по убыванию остатка (при равенстве — больший МВт, затем id). Пишет
  `studies/<id>/result.json` и `allocation.csv`, публикует `study_done`.

## API

| Метод | Путь | Кто | Что |
|---|---|---|---|
| GET | `/v1/ping` | все | healthz |
| POST | `/v1/feeders` | engineer | фидер: `code`, `substation`, `voltageKv` (10/35/110/220), `capacityMw`, `loadMw` |
| GET | `/v1/feeders/:feederId` | applicant, engineer, regulator | карточка фидера |
| POST | `/v1/feeders/:feederId/applications` | applicant | заявка: `applicantName`, `technology`, `capacityMw`; снимок в S3 и `application_queued` |
| GET | `/v1/applications/:applicationId` | владелец, engineer, regulator | карточка заявки (чужой заявитель — 403) |
| POST | `/v1/studies` | engineer | кластерное исследование по `substation`: забирает все `capacity_ok` заявки подстанции |
| GET | `/v1/studies/:studyId` | engineer, regulator | карточка исследования |
| GET | `/v1/studies/:studyId/allocation.csv` | engineer, regulator | CSV распределения из S3 (написан Python) |
| GET | `/v1/board` | engineer, regulator | счётчики, суммарные МВт, распределённые центы, метрики |

Один фидер на `code` (повтор — 409). Заявка проходит
`queued → capacity_ok → studying → approved` либо `queued → rejected`.
Повторный `startStudy` по той же подстанции заберёт только новые
`capacity_ok`. Заявитель не читает чужие заявки и CSV исследования; старт
исследования — только engineer.

## Запуск

```bash
# компилятор: свежий checkout chubakur/arcod
node /path/to/arcod/bin/arcod.mjs check .
node /path/to/arcod/bin/arcod.mjs build --impl .
node /path/to/arcod/bin/arcod.mjs run --impl --port 8094 .
# Api 8094, CapacityChecker 8095, ClusterStudy 8096, ISO mock 9097
ARCOD_JS=/path/to/arcod/bin/arcod.mjs ./smoke.sh
node /path/to/arcod/bin/arcod.mjs run --down --impl .
```

Пользователи Keycloak: `eng1/eng1` (engineer), `app1/app1`,
`app2/app2` (applicant), `reg1/reg1` (regulator). Мок ISO `services:9097`
отдаёт `POST /v1/approve`, журнал вызовов — `GET /v1/log`.

Smoke поднимает семь систем и проверяет: 401 анониму, 403 заявителю на создание
фидера/старт исследования/чужую заявку/CSV, 400 на напряжение, нагрузку,
технологию и пустую подстанцию, 409 на дубль фидера; три фидера
(F-NORTH-1 40/35, F-NORTH-2 30/20, F-SOUTH-1 35 кВ 20/5). Заявки: 4 МВт solar
на F1 → `capacity_ok`, headroom 5; 3 МВт wind на F2 → `capacity_ok`, headroom
10; 3 МВт gas на F1 при уже занятых 4 МВт → `rejected`,
`insufficient_headroom`, headroom 1, письмо; 2 МВт wind на F3 (35 кВ) →
`rejected`, `voltage_below_wind_requirement`, второе письмо. Кластер
North: 2 участника, 7 МВт, стоимость 380000 ¢; Python делит 217143 ¢ (4 МВт,
5714 б.п.) и 162857 ¢ (3 МВт, 4285 б.п.), CSV из S3. ISO-мок вызван один раз
(totalMw 7, 380000), два письма `Interconnection approved`, борд: 3 фидера,
4 заявки, 1 исследование, 2 approved, 2 rejected, 7 МВт, 380000 ¢, 1 метрика.
В конце `PASS`.

### Компонент → provider

| Компонент | Provider |
|---|---|
| Api | `sql` → PostgreSQL, `queue` → Redis, `blob` → MinIO/S3, `mail` → Mailpit, `identity` → Keycloak, `olap` → ClickHouse, `ids` → local, `endpoint` → ISO |
| CapacityChecker | `queue` → Redis, `blob` → MinIO/S3 |
| ClusterStudy | `queue` → Redis, `blob` → MinIO/S3 |
| services (ISO mock) | отдельный контейнер из корневого `compose.override.yml`, имя `services:9097` |

Внешние системы в compose: PostgreSQL, Redis (queue), MinIO/S3, Keycloak,
Mailpit, ClickHouse и ISO-мок — семь. `arcod check` — 0 ошибок (12
предупреждений: W015 на неиспользованный `Unavailable`, остальные W012 «нет
примеров»). Три рантайма: Node Api, Go CapacityChecker, Python ClusterStudy.

## Опыт использования Arc

Что получилось:

* Цепочка из трёх рантаймов на одном модуле: Node — дверь и SQL, Go —
  проверка мощности/напряжения из S3-снимка, Python — кластерное исследование,
  распределение стоимости и CSV. `arcod check` — 0 ошибок, `build --impl` —
  успешно, smoke — PASS на чистом компиляторе `origin/main` (`7b98fa7`).
* Go-консьюмер читает JSON-снимок из S3 через `io.BlobGet`, пишет вердикт
  `io.BlobPut` и публикует `capacity_checked` (`io.QueuePublish` возвращает
  `(id, err)`); Go-сигнатура с `actor *arcodio.Actor` работает.
* Boolean в job-параметрах проверкой принимается, но для сообщения Go→Node
  выбран явный флаг `1/0` — он же сравнивается в теле без приведения типов.
* Node `io.olapAppend` принимает третий аргумент
  `{ idempotencyKey: 'grid-study:' + studyId }`; повтор `finalizeStudy`
  защищён состоянием Study/Application и ISO-ref, так что метрика не удвоится.
* Python импортирует `csv`, `json`, `io.StringIO`; целочисленное деление
  и распределение остатков центов работает без внешних библиотек.
* `compose.override.yml` подхватывается сборкой; ISO-мок доступен как
  `http://services:9097` из `io.remote`.

## Чего не хватило

* **Python-кит не несёт OLAP.** `ClusterStudy` — естественный писатель
  метрики `GridMetric` в ClickHouse, но `uses analytics: olap` у сервиса на
  `language: python` даёт `A115: the Python kit does not carry uses analytics:
  olap yet`, а в сгенерированном `arcodio.py` нет `io.olapAppend`. Пришлось
  отдавать метрику в Node-job `finalizeStudy` через `study_done` — лишний
  hop и лишний Node-писатель. Заведено:
  [#150](https://github.com/chubakur/arcod/issues/150).

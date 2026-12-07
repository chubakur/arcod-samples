# 079 — Schedule Forge

Планировщик периодических доставок: расписание владеет набором строк в S3 и
правилом запуска (`@every 4s` или пятипольный cron), тик-цикл находит должные
расписания, Go-планировщик режет набор на батчи, Node доставляет каждый батч во
внешний шлюз (с отложенным ретраем), Go-коллектор закрывает прогон ровно один
раз, Node пишет итог, Python считает отчёт и кладёт JSON в S3.

Это не «сервис + kv»: **шесть внешних систем**, три рантайма (Node + Go +
Python), **семь фоновых заданий** и настоящий отложенный ретрай через брокер.

## Компоненты

```
                        ┌────────────────────────────────────────┐
  client ─────────────► │ Api (Node)                             │
                        │ schedules, runs, tick clock, deliver   │
                        │ Postgres · Redis · S3 · Keycloak·Mail  │
                        └───┬──────────────▲──────────────▲──────┘
              run_requested │              │ run_completed │ report_ready
                            ▼              │               │
                 ┌────────────────────┐    │      ┌────────┴─────────┐
                 │ Planner (Go)       │    │      │ Analyst (Python) │
                 │ plan: split batches│    │      │ report: p95,     │
                 │ collect: close run │────┘      │ retry overhead   │
                 │ S3 · Redis · queue │           │ S3 · queue       │
                 └─────────┬──────────┘           └──────────────────┘
                           │ batch_requested
                           ▼
                 ┌────────────────────┐   HTTP   ┌──────────────────┐
                 │ Api.deliver        │─────────►│ delivery gateway │
                 │ retry via publish  │  202/5xx │  (host mock)     │
                 │ Later              │          └──────────────────┘
                 └────────────────────┘
```

### Компонент → provider

| Компонент | Что делает | Provider |
|---|---|---|
| `Api` (Node) | дверь, SQL-метаданные, тик-цикл, доставка батчей, итог прогона, письма | `sql` → postgres, `kv`/`queue` → redis, `blob` → s3, `identity` → keycloak, `mail` → mailpit, `ids` → local, `SinkApi` → endpoint |
| `Planner` (Go) | читает набор из S3, режет на батчи, считает ожидаемое число, закрывает прогон по счётчикам | `blob` → s3, `kv` + `queue` → redis |
| `Analyst` (Python) | читает summary из S3, считает quality, retry overhead и p95 размера батча | `blob` → s3, `queue` → redis |
| Postgres | расписания, прогоны, батчи | контейнер `db` |
| Redis | очередь `tick`, `run_requested`, `batch_requested`, `batch_done`, `run_completed`, `report_requested`, `report_ready`; счётчики и claim-ключи | контейнер `queue` |
| MinIO/S3 | наборы, батчи, план, summary, отчёты | контейнер `s3` |
| Keycloak | пользователь и email владельца | контейнер `idp` |
| Mailpit | письмо о создании, алерт о провале, отчёт | контейнер `mailpit` |
| Delivery gateway | принимает батч, считает вызовы, отдаёт 503/500 по сценарию | host-мок на `8094` |

Внешних систем — **6**: PostgreSQL, Redis, S3, Keycloak, Mailpit и шлюз
доставки. Плюс локальные `ids`.

## Как устроен запуск

1. `POST /v1/schedules` принимает `{name, rule, channel, content, batchSize,
   maxAttempts}`. Тело становится объектом `datasets/<id>.jsonl`; строка
   `Schedule` хранит ключ, размер, число строк и правило. `nextAt = now`, то
   есть первый прогон ближайший.
2. В `createSchedule` один раз берётся claim `clock:boot` и публикуется
   `tick {seq:1}`. Больше cron-цикла в Arcod нет (#12/#40), поэтому часы — это
   цепочка отложенных сообщений.
3. `tick` берёт claim на `clock:seq:<n>`, **сразу** публикует следующий тик
   через `queuePublishLater(2s)` (плохое расписание не останавливает часы),
   затем `find` по `{paused:false, nextAt <= now}`. Для каждого должного
   расписания `updateWhere({id, nextAt})` — атомарный claim (ровно один тик
   начинает прогон), `nextAt` сдвигается, создаётся `ScheduleRun`, в очередь
   уходит `run_requested`.
4. `Planner.plan` читает набор, делит на батчи, **сначала** пишет
   `run:<id>:total` в Redis, затем каждый батч в S3 и `batch_requested`.
5. `Api.deliver` читает батч, зовёт `SinkApi.deliver` через `io.remote`.
   Не-2xx и исключение — не потеря: пока есть попытки, задание публикует
   `batch_requested` с `attempt+1` через `queuePublishLater(2s)`. Только
   последняя попытка шлёт `batch_done {ok:false}`.
6. `Planner.collect` дедупит терминальные сообщения claim-ключом
   `run:<id>:batch:<index>`, двигает `done/failed/attempts` через `INCR` и,
   когда `done+failed == total`, под claim `run:<id>:closed` публикует
   `run_completed`.
7. `Api.completeRun` пишет фазу, счётчики, quality; ведёт `failStreak`
   (три провала подряд — пауза), пишет `runs/<id>/summary.json` и просит
   Python-отчёт. При провале — письмо владельцу.
8. `Analyst.report` читает summary, считает `qualityPct`, `retryOverhead`,
   `batchBytesP95`, пишет `reports/<id>.json` и публикует `report_ready`.
9. `Api.attachReport` прикрепляет ключ отчёта и отправляет письмо.
   `GET /v1/runs/:id/report` отдаёт JSON байтами из S3.

## API

| Метод | Путь | Что |
|---|---|---|
| `GET` | `/v1/ping` | health без авторизации |
| `POST` | `/v1/schedules` | создать расписание и набор; 201 |
| `GET` | `/v1/schedules` | свои расписания |
| `GET` | `/v1/schedules/:id` | расписание, `nextAt`, `runCount`, `failStreak` |
| `POST` | `/v1/schedules/:id/pause` | остановить часы; 200 |
| `POST` | `/v1/schedules/:id/resume` | снова активно и должно сейчас; 200 |
| `POST` | `/v1/schedules/:id/trigger` | ручной прогон даже на паузе; 202 |
| `GET` | `/v1/runs?scheduleId=...` | прогоны расписания |
| `GET` | `/v1/runs/:id` | прогон: фаза, батчи, попытки, quality, отчёт |
| `GET` | `/v1/runs/:id/report` | JSON-отчёт файлом |
| `GET` | `/v1/stats` | расписания, прогоны, delivered/failed, retried, quality |

Все операции, кроме `ping`, требуют `Authorization: Bearer <token>`;
владелец берётся из `io.actor()`.

## Запуск

```bash
cd 079-schedule-forge
arcod check
arcod build --impl --port 8097
arcod run --impl --port 8097
# Api :8097, Planner :8098, Analyst :8099, шлюз-мок — отдельно на :8094
```

Остановка:

```bash
arcod run --down --impl
# или
docker compose -f .arcod/build/docker-compose.yml down -v
```

Smoke сам поднимает мок шлюза и чистый стек, прогоняет сценарии и всё гасит:

```bash
./smoke.sh
```

Ожидаемый хвост:

```
delivered: 3 batches, 4 attempts (one 503 retried)
report: quality=100 retryOverhead=1 p95=66
paused at runCount=2, unchanged after 6s
manual run ... delivered
run ...: 1 of 2 batches failed
messages: 6 (a few more if extra clock runs land)
cron nextAt=2026-12-07T14:10:00Z
schedules=3 runs=5 delivered=4 failed=1 retried=3 quality=80%
403 and 404
PASS: 3 runtimes, 6 systems, 7 jobs, cron clock, delayed retry and report
```

## Опыт использования Arc

**Что сработало хорошо**

* Три рантайма в одном модуле: Node-дверь и доставка, Go-планировщик и
  коллектор, Python-отчёт. Один Redis и один S3 без ручной склейки.
* `queuePublishLater` — настоящий отложенный ретрай: батч с 503 не занимает
  поток, а возвращается через брокер; smoke видит 4 попытки на 3 батча.
* `claim` (`SET NX`) в Node и Go даёт и одноразовый старт часов, и защиту от
  повторного закрытия прогона при at-least-once доставке.
* `updateWhere` с фильтром по `nextAt` — атомарный claim расписания; два тика
  не запускают один прогон дважды.
* `io.remote` + внешний `endpoint` и `file: "application/json"` работают
  предсказуемо; `io.remote` отдаёт `{status, body}`, 503 ловится в `catch`.

**Чего не хватило**

* **Cron-раннера нет (#12, #40).** `workflow trigger cron(...)` — только данные
  в манифесте, `job` расписание не принимает. Пришлось строить часы из
  самопубликующихся отложенных сообщений и запускать их из `createSchedule`.
  Нет и стартового хука (#120): после рестарта сервиса цепочка тиков не
  восстанавливается сама, пока не создадут новое расписание. Для настоящего
  планировщика нужен либо cron-раннер, либо `onStart`/повторяющийся job.
* **Go KV: два пространства имён (#90).** `KV.Set` пишет `msg:<key>`,
  `KV.Get` читает `msg:`, а `KV.Incr` пишет сырой `<key>`. Прочитать счётчик
  можно только `GetRaw`/`Counter`; `Get` молча возвращает пустую строку.
  Первая версия коллектора именно на этом и зависла: `total` был записан
  `Set`, а `done` — `Incr`, и `Get` не видел ни одного. В README это правило
  вынесено явно; issue #90 закрыт с обходом `GetRaw`.
* **Go без entity-SQL (#117).** Планировщик и коллектор не могут писать
  `ScheduleRun` через `io.insert`; доступен только kv-фасад и сырой
  `PG.Query`. Итог пишет Node. Для счётчиков и S3 хватает, но «Go —
  единственный писатель таблицы» сегодня не собрать.
* **Python без SQL (#110, #92).** Аналитик читает готовый summary из S3, а не
  `ScheduleRun`, иначе второй SQL-сервис в той же базе ломает миграции.
* **Лимит тела 64 КиБ (#115).** Набор ограничен 55 000 байт в `createSchedule`;
  для больших данных нужен прямой upload в S3 (presigned, #97 уже есть) вместо
  тела запроса.
* **Нет потока/стриминга (#119).** Отчёт читается и пишется целиком; для очень
  больших наборов нужен потоковый S3, которого в `io` нет.

## Проверки

* `arcod check` — **0 ошибок** (13 W012: у операций нет примеров).
* `./smoke.sh` — **PASS**: 3 рантайма, 6 систем, 7 заданий; ретрай 503,
  пауза, ручной прогон, провал мёртвого шлюза с письмом, cron `nextAt`.

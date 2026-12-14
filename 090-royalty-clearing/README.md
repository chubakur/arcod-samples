# 090 — Royalty clearing

Клиринг музыкальных роялти: лейбл регистрирует произведение с долями автора и
издателя, дистрибьютор присылает CSV использования за период, Go-гард проверяет
каждую строку по замороженной карте ставок, Python делит деньги, Node записывает
выписки, рассылает их и отчитывается перед обществом по коллективным правам.

## Компоненты

```
                 POST /v1/batches (CSV, base64)
 distributor ─────────────────────────────────┐
                                              v
                                        ┌──────────┐   usage/<id>.csv   ┌─────────┐
                                        │ Api      │   rates/<id>.json  │  MinIO  │
                                        │ (Node)   │───────────────────>│   S3    │
                                        └────┬─────┘                    └────┬────┘
                                             │ usage_uploaded                │
                                             v                               │
                                        ┌──────────┐  читает CSV + rates    │
                                        │UsageGuard│<───────────────────────┘
                                        │  (Go)    │  manifest/<id>.json
                                        └────┬─────┘───────────────> S3
                                             │ usage_validated
                                             v
                                        ┌──────────┐  читает manifest+rates
                                        │ Settler  │<────────────── S3
                                        │ (Python) │  statements/<period>/...
                                        └────┬─────┘───────────────> S3
                                             │ settlement_ready
                                             v
                                        ┌──────────┐  SQL: works, batches,
                                        │ Api      │  statements, period_runs
                                        │ (Node)   │──> PostgreSQL
                                        └──┬───┬───┘
                          mail.send        │   │  io.remote
                                  ┌────────v   v──────────┐
                                  │ Mailpit  Society mock │
                                  └───────────────────────┘
                                             │ analytics.append
                                             v
                                        ClickHouse
```

* **Api (Node)** — единственный писатель SQL. Хранит произведения, партии,
  выписки и закрытия периода. Замораживает карту ставок в S3 при загрузке,
  чтобы позднее изменение долей не пересчитало уже принятый период. Рассылает
  выписки, вызывает общество и пишет метрики в ClickHouse.
* **UsageGuard (Go)** — консьюмер `usage_uploaded`. Читает сырой CSV и карту
  ставок из S3, проверяет ISRC/площадку/прослушивания/сумму, агрегирует
  совпавшие строки в манифест и публикует `usage_validated`; битый файл
  уходит в `usage_rejected`.
* **Settler (Python)** — консьюмер `usage_validated`. Делит каждую сумму по
  basis points, сливает партию в выписки периода (повторный `batchId` не
  оплачивается дважды) и пишет JSON + CSV в S3, затем публикует
  `settlement_ready`.

## API

| Метод | Путь | Кто | Что |
|---|---|---|---|
| GET | `/v1/ping` | все | healthz |
| POST | `/v1/works` | label | зарегистрировать произведение; `writerBps` 0..10000, остаток — издателю |
| GET | `/v1/works/:isrc` | все | карточка произведения |
| POST | `/v1/batches` | distributor | CSV использования (`content` — base64, `max: 2mb`), `clientBatchId` идемпотентен |
| GET | `/v1/batches/:batchId` | distributor, accountant | состояние партии и счётчики |
| GET | `/v1/statements?period=YYYY-MM` | distributor, accountant | выписки периода |
| GET | `/v1/periods/:period/statement.csv` | distributor, accountant | CSV периода из S3 |
| GET | `/v1/board` | accountant | произведения/партии/выписки/сумма/метрики/прослушивания |

CSV: `isrc,plays,territory,grossCents`. Строка с неизвестным ISRC попадает в
`unmatched` и не оплачивается; строка с битым ISRC/площадкой/числом — в
`rejected`. Файл, где не совпала ни одна строка, отклоняется целиком.

## Запуск

```bash
# компилятор: свежий checkout chubakur/arcod
node /path/to/arcod/bin/arcod.mjs check .
node /path/to/arcod/bin/arcod.mjs build --impl .
cp compose.override.yml .arcod/build/docker-compose.override.yml
node /path/to/arcod/bin/arcod.mjs run --impl --port 8097 .
# Api 8097, UsageGuard 8098, Settler 8099, society mock 9096
./smoke.sh              # ARCOD_JS=/path/to/arcod/bin/arcod.mjs ./smoke.sh
node /path/to/arcod/bin/arcod.mjs run --down --impl .
```

Пользователи Keycloak: `label1/label1`, `dist1/dist1`, `acct1/acct1`.

Smoke поднимает семь систем, проверяет границы ролей, отказ битого файла,
PASS-путь с одним неизвестным ISRC, три выписки (издатель один — его строки
агрегированы), CSV, письма, отчёт общества и борд.

### Компонент → provider

| Компонент | Provider |
|---|---|
| Api | `sql` → PostgreSQL, `queue`/`kv` → Redis, `blob` → MinIO/S3, `mail` → Mailpit, `identity` → Keycloak, `olap` → ClickHouse, `ids` → local, `endpoint` → SocietyGateway |
| UsageGuard | `queue` → Redis, `blob` → MinIO/S3 |
| Settler | `queue` → Redis, `blob` → MinIO/S3 |
| society (mock) | отдельный контейнер из `compose.override.yml`, имя `society:9096` |

Внешние системы в compose: PostgreSQL, Redis (queue + kv), MinIO/S3, Keycloak,
Mailpit, ClickHouse и мок общества — семь.

## Опыт использования Arc

Что получилось:

* `arcod check` — 0 ошибок (10 W012: у операций нет `examples`); `build --impl`
  собрал три рантайма из одного модуля.
* Межъязыковой S3 работает без префиксных обходов: Node пишет
  `usage/<id>.csv`, Go читает тот же ключ; Go пишет `manifest/<id>.json`,
  Python читает; Python пишет `statements/<period>/*`, Node читает. Это
  проверка закрытых #76/#93 на новом примере.
* Очередь между рантаймами: Go публикует `usage_validated`, Python его
  потребляет; Python публикует `settlement_ready`, Node потребляет. Поля
  сообщений объявлены в job-параметрах, #140 не проявляется.
* Python-консьюмер импортирует `csv`/`io.StringIO` и собирает выписку
  (закрытые #113/#128 в силе).
* Go-гард использует `regexp` для ISRC и территории (#112) и `encoding/json`
  для манифеста.
* `compose.override.yml` переживает `arcod build` и подключается вторым
  `-f`: мок общества — контейнер в сети проекта, Node ходит на
  `http://society:9096`, без `host.docker.internal`. Это живая проверка #144.
* Роли Keycloak, `io.actor().email`, `io.mailSend`, `io.aggregate`,
  `io.olapAppend`/`olapSelect`, `io.remote` — работают в заявленных сигнатурах.

Чего не хватило (и что обошли):

1. **Go: `encoding/csv` нет в allowlist.** Тело может импортировать
   `encoding/json`, `regexp`, `strconv`, `strings`, но не `encoding/csv`.
   CSV разбирается `strings.Split` по запятой; кавычки и запятые в полях не
   поддерживаются. — [#148](https://github.com/chubakur/arcod/issues/148).
2. **Compose: оверрайд не берётся из корня модуля.** `arcod build` сохраняет
   `.arcod/build/docker-compose.override.yml`, но файл `compose.override.yml`
   рядом с `main.arc` сам не копируется: smoke делает `cp` руками. — [#147](https://github.com/chubakur/arcod/issues/147).
3. **Python-джоб и внешний сервис.** `io.remote` из Python-консьюмера на
   холодном старте даёт `Errno 101`/`-2` (#143), поэтому отчёт обществу
   делает Node, а Python остаётся на S3 и очереди. — [#143](https://github.com/chubakur/arcod/issues/143).
4. **Почта — один адресат.** `mail.to` не принимает список/cc, поэтому три
   выписки — три отдельных письма. — [#139](https://github.com/chubakur/arcod/issues/139).
5. **Go-тела по-прежнему руками.** `arcod impl` помечает go-операции
   `skipped: go body is hand-written` и не пишет для них файл (#146); сигнатуру
   `func opValidate(io *arcodio.IO, in map[string]any)` приходится помнить.
   — [#146](https://github.com/chubakur/arcod/issues/146).

Ограничения примера: один сеттлмент на период (повторный батч того же периода
сливается в те же выписки, но `PeriodRun` уже отчитан — для демо периоды
разные); мок общества хранит отчёты в памяти; CSV без кавычек.

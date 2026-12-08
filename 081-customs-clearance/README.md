# 081 — Customs Clearance

Таможенный брокер: декларация на импорт проходит **ценовую классификацию в Go**,
**проверку контрагента в Python** и **решение в Node** — либо отказ, либо
обращение к таможенному шлюзу по HTTP. Это не «сервис + kv»: **семь внешних
систем**, три рантайма и четыре фоновых консьюмера.

Поток собран как цепочка сообщений: дверь только публикует, каждый следующий
шаг — отдельный job, а статус декларации (submitted → priced → cleared /
inspection / rejected) показывает, где цепочка находится.

## Компоненты

~~~
 client ── POST /declarations, /lines, /submit ──► Api (Node)
                                                    │  Declaration, DeclarationLine
                                                    │  declaration_submitted (linesJson)
                                                    ▼
                                          Classifier (Go)
                                     HS chapter, rate, duty, VAT
                                     StoreUpdate per line (record verbs)
                                                    │  lines_priced
                                                    ▼
                                      onPriced (Node)
                              totals → Declaration, snapshot → S3
                                                    │  screening_requested
                                                    ▼
                                          Screener (Python)
                                  denied list + snapshot from S3
                                  token match → evidence CSV → S3
                                                    │  screening_done
                                                    ▼
                                        decide (Node)
                         risk ≥ 70 ──► inspection + письмо
                         иначе ──► Customs.submit (HTTP mock)
                                    ├─ cleared  → entryNumber, ClickHouse, письмо
                                    └─ rejected → note, письмо
~~~

## Компонент → provider

| Компонент | Роль | Provider |
|---|---|---|
| `Api` (Node) | декларации, строки, submit, решение, аналитика, письма | PostgreSQL, Redis (queue + kv), S3, ClickHouse, Keycloak, Mailpit, Customs mock |
| `Classifier` (Go) | HS-классификация, пошлина и VAT по каждой строке, запись строк рекорд-вербами | PostgreSQL, Redis (queue) |
| `Screener` (Python) | чтение списка и снапшота из S3, token-match, evidence CSV, score | S3, Redis (queue) |
| PostgreSQL | `Declaration`, `DeclarationLine`, `ScreenResult`, `Failure` + outbox | контейнер `db` |
| Redis | очереди `declaration_submitted`, `lines_priced`, `screening_requested`, `screening_done`; TTL-счётчик дедупа | контейнер `queue` |
| MinIO/S3 | `parties/denied.json`, `screen/<id>.json`, `evidence/<id>.csv` | контейнер `s3` |
| ClickHouse | `DutyEvent` по главам HS, TTL 365 дней | контейнер `olap` |
| Keycloak | пользователи ann/ben, роли из токена | контейнер `idp` |
| Mailpit | письма «cleared», «inspection required», «rejected» | контейнер `mailpit` |
| Customs authority | приём декларации, entry number, отказ, 503 | `mocks/customs.mjs` на хосте :9098 |

## API

| Метод | Путь | Что делает |
|---|---|---|
| GET | `/v1/ping` | живость |
| POST | `/v1/declarations` | создать декларацию (201) |
| POST | `/v1/declarations/:id/lines` | добавить строку, пока статус `draft` (201) |
| POST | `/v1/declarations/:id/submit` | запустить цепочку (202) |
| GET | `/v1/declarations/:id` | карточка: статус, пошлина, VAT, entry number |
| GET | `/v1/declarations` | декларации брокера |
| GET | `/v1/declarations/:id/lines` | строки с HS-кодом и пошлиной |
| GET | `/v1/declarations/:id/screen` | результат скрининга |
| GET | `/v1/declarations/:id/evidence` | CSV-доказательство из S3 (`text/csv`) |
| POST | `/v1/parties` | зарегистрировать denied-party список (`list<Party>`) |
| GET | `/v1/analytics` | пошлины и VAT по главам HS из ClickHouse |
| GET | `/v1/stats` | счётчики и суммы |

## Поток

1. `addLine` пишет `DeclarationLine` с пустым `hsCode` и увеличивает
   `lines`/`valueCents` декларации через `updateWhere {inc}`.
2. `submitDeclaration` замораживает строки в `linesJson` и публикует
   `declaration_submitted`; статус — `submitted`.
3. Go-`price` разбирает батч, определяет главу по описанию (84/85/90/61/99),
   считает пошлину и VAT в центах и пишет каждую строку
   `StoreUpdate("declarationline", …)`. Затем публикует `lines_priced`.
4. Node-`onPriced` ставит итоги на декларацию, кладёт снапшот в
   `screen/<id>.json` и публикует `screening_requested`.
5. Python-`screen` читает снапшот и `parties/denied.json`, нормализует имена
   в токены, сравнивает импортёра и товары с именами/алиасами, учитывает
   страну происхождения, пишет `evidence/<id>.csv` и публикует score.
6. Node-`decide` пишет `ScreenResult`. При score ≥ 70 — `inspection` и
   письмо, шлюз не вызывается. Иначе — `Customs.submit`; 503 с JSON-телом
   возвращается как `{status: 503, body}` (это ответ, не исключение),
   поэтому тело само бросает ошибку и очередь повторяет сообщение. После
   `cleared` пишется entry number, строки `DutyEvent` по главам и письмо;
   после `rejected` — причина и письмо.

## Запуск

~~~bash
arcod check
arcod build --impl --port 8093
arcod run --impl --port 8093     # Api :8093, Classifier :8094, Screener :8095
./smoke.sh                       # PASS в конце; чистит контейнеры и .arcod
arcod run --down --impl
~~~

Смоук поднимает мок таможни на :9098 и гоняет: 401 анониму, регистрацию
denied-party списка, чистую декларацию (две строки, главы 84/85, пошлина 5960,
VAT 23592, entry number, CSV evidence), импортёра из списка (score 100 →
inspection без вызова шлюза), отказ шлюза (причина на декларации), 503 на
первом обращении и успешный ретрай, запрет повторного submit (409), rollup по
главам в ClickHouse, итоговые счётчики и четыре письма.

## Опыт использования Arc

Что сработало хорошо:

- Три рантайма в одном модуле: Node — дверь и решения, Go — батч строк и
  рекорд-вербы, Python — S3 и CSV. Ни один не «владеет» потоком целиком.
- Go-консьюмер получает батч строк в сообщении, поэтому ему не нужен второй
  SQL-клиент для чтения: только `StoreUpdate` по уже созданным строкам.
- `list<Party>` как параметр операции принялся и **не создал таблицу**:
  список контрагентов уходит в S3 одним JSON, без обходного
  `deniedJson: string` (проверено на 0.1.0).
- Ответ-файл `file: "text/csv"` отдаёт байты из S3 с правильным
  content-type; `blobGetBytes` возвращает Buffer.
- `olapAppend` с `idempotencyKey` на главу и `olapSelect groupBy` дали
  rollup по HS без отдельной таблицы.
- `io.counter('screenrow:<id>', 1, 3600)` не дал повторной доставке добавить
  вторую строку скрининга после ретрая.
- JSON-тело 5xx от внешнего сервиса — это ответ `{status, body}`, а не
  исключение. Это документировано, но легко пропустить: без явной проверки
  `reply.status >= 500` job молча трактует 503 как бизнес-отказ и не
  ретраится. В примере проверка есть.

## Чего не хватило

| Пункт | Issue |
|---|---|
| Go-хелпер в отдельном файле отклоняется: `helpers.go` без `func op<Name>` не собирается, общие функции приходится вставлять в файл операции | [#129](https://github.com/chubakur/arcod/issues/129) |
| Go-рекорд-вербы берут имя таблицы из типа в нижнем регистре без snake_case: `DeclarationLine` → `declarationline`; `"DeclarationLine"` — quoted identifier и ошибка | [#127](https://github.com/chubakur/arcod/issues/127) |
| Python-тело не может импортировать `io` (и `io.StringIO`): для `csv.writer` приходится писать свой `_Sink` с `write` | [#128](https://github.com/chubakur/arcod/issues/128) |

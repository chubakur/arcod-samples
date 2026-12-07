# 067 — CarbonRegistry

Реестр углеродных единиц: выпуск партий (vintage + блок серийных номеров),
передача прав, погашение (retirement) и сертификат погашения. Система
трёхъязычная и с одним писателем в Postgres:

- **Api (Node)** — единственная публичная дверь: Keycloak, проверки владения,
  объект-аттестация в S3, асинхронные шаги, архив в ClickHouse, письма.
- **Ledger (Python)** — система записи: владеет Postgres и является
  **единственным SQL-писателем** в модуле. Все инварианты реестра (серия
  выпускается один раз, тонна гасится один раз) — условные UPDATE в
  Python-телах.
- **Guard (Go)** — проверяющий серийные номера: читает аттестацию, которую
  Node положил в S3, сверяет блоки с картой диапазонов в Redis и отвечает
  вердиктом в очередь.

Это не «сервис + kv»: три рантайма в одном модуле, **шесть внешних систем**
(Postgres, Redis, S3, ClickHouse, Keycloak, Mailpit), **три фоновых
консьюмера** (Go guard, Node finish, Node certify) и отдельный консьюмер
архива. Python здесь не «аналитик рядом», а владелец схемы.

## Компоненты

```
 createProject / issueBatch        ┌──────────────────────────────┐
──────────────────────────────▶  │ Api (Node)                   │──▶ S3:
 transfer / retire                 │  Keycloak, ownership, jobs   │     attestations/<batch>.txt
 certificate / stats / activity    │  archive → ClickHouse        │     certificates/<ret>.txt
                                   │  letters → Mailpit           │──▶ ClickHouse: Activity
                                   └───────┬──────────────▲───────┘
                                           │ remote       │ batch_guard
                                           ▼              │
                                   ┌──────────────────────┴───────┐
                                   │ Ledger (Python)              │──▶ Postgres:
                                   │  Project, Batch, Holding,    │      единственный SQL-писатель
                                   │  Movement, Retirement        │
                                   │  условные UPDATE + aggregate │
                                   └──────────────────────────────┘

 issueBatch ──▶ arcod:q:batch_issue ──▶ Guard (Go):
                 S3 attestation + Redis ranges:<project> ──▶ arcod:q:batch_guard
 transfer ────▶ arcod:q:activity ──▶ Api.recordActivity ──▶ ClickHouse
 retire ──────▶ arcod:q:activity + arcod:q:certify ──▶ Api.certify ──▶ S3 + Postgres + mail
```

Поток выпуска:

1. `POST /v1/projects/:id/batches` → Api проверяет владельца через
   `LedgerApi.project`, просит Ledger выделить блок серий (агрегат
   `max(serialEnd)+1`) и получает строку в статусе `pending`.
2. Api пишет `attestations/<batchId>.txt` в S3 (проект, vintage, диапазон) и
   просит Ledger сохранить ключ, затем публикует `batch_issue`.
3. Go Guard читает объект из S3, проверяет, что блоки аттестации без разрывов
   покрывают заявленный диапазон, сверяет его с
   `ranges:<projectId>` в Redis и публикует `batch_guard` с вердиктом.
4. Node `finish` применяет вердикт через `LedgerApi.activateBatch`
   (`pending → active | rejected`) и шлёт письмо владельцу.
5. `POST .../transfers` — Ledger условно уменьшает holding отправителя
   (`quantity >= n`) и увеличивает holding получателя.
6. `POST .../retirements` — Ledger условно уменьшает holding и
   `Batch.available` (с компенсацией, если второй шаг не прошёл), пишет
   `Retirement`; Api публикует `activity` и `certify`.
7. `certify` собирает сертификат из строки реестра, кладёт его в S3,
   записывает ключ в Postgres и шлёт письмо бенефициару.
8. `activity` читает суммы из ClickHouse: это доказательство цепочки
   очередь → job → OLAP.

## Компонент → provider

| Компонент | Роль | Provider |
|-----------|------|----------|
| Api (Node) | HTTP, Keycloak, S3, письма, архив, завершение выпуска | keycloak, s3, clickhouse, mailpit, redis (queue) |
| Ledger (Python) | система записи: выдача, holdings, передачи, погашения, агрегаты | postgres (`db`) |
| Guard (Go) | проверка аттестации и карты серий | s3, redis (kv + queue) |
| Postgres | Project, Batch, Holding, Movement, Retirement | `db` |
| Redis | темы `batch_issue/batch_guard/activity/certify`, карта `ranges:<project>` | `queue` |
| S3 (Moto) | аттестации выпусков, сертификаты погашения | `s3` |
| ClickHouse | append-only журнал передач и погашений | `clickhouse` |
| Keycloak | ann (владелец) и ben (другая организация) | `idp` |
| Mailpit | письма «verified / rejected / certificate` | `mailpit` |

Внешних систем шесть. Внутренний HTTP Ledger (`http://service-ledger:3000`)
— контракт `LedgerApi`, отдельного контейнера-провайдера не добавляет.

## API

| Метод | Путь | Auth | Что делает |
|-------|------|------|------------|
| POST | `/v1/projects` | да | проект реестра (код уникален) |
| POST | `/v1/projects/:id/batches` | да | выпуск партии → 202 pending + job |
| GET | `/v1/batches/:id` | да | партия, движения, погашения, проект |
| POST | `/v1/batches/:id/transfers` | да | передача от подписанта другому холдеру |
| POST | `/v1/batches/:id/retirements` | да | погашение тонн бенефициару |
| GET | `/v1/batches/:id/holdings` | да | остатки по холдерам |
| GET | `/v1/projects/:id/stats` | да | issued / available / retired / batches |
| GET | `/v1/projects/:id/activity` | да | суммы из ClickHouse |
| GET | `/v1/retirements/:id/certificate` | да | `text/plain` сертификат из S3 |
| GET | `/v1/ping` | нет | проба Api, Ledger (8093) и Guard (8094) |

Ошибки: аноним — 401, чужой проект/партия/сертификат — 403, повторный код
проекта — 409, перерасход холдинга или погашение больше остатка — 409,
сертификат ещё не готов — 503 Unavailable (объявленная ошибка, не 500).

## Запуск

```bash
arcod check                    # 0 ошибок, 24 W012 (нет examples)
arcod build --impl --port 8092
./smoke.sh                     # check + build + compose + сценарий, в конце PASS
```

Остановка: `arcod run --down --impl` или
`docker compose -f .arcod/build/docker-compose.yml down -v`.

Порты: Api 8092, Ledger 8093, Guard 8094.

## Сценарий smoke

1. Анонимное создание проекта → 401; создание → 201; повтор кода → 409.
2. Выпуск: quantity 0 → 400, чужой пользователь → 403, владелец → 202
   `pending`, затем Go-guard → `active`, серии 1–500.
3. В S3 есть `objects/attestations/<batch>.txt`, в Redis —
   `msg:ranges:<project>` с этим batch.
4. Передача: чужой → 403, на себя → 400, 100 тонн → 201, перерасход → 409;
   holdings ann 400 / ben 100.
5. Погашение 450 при остатке 400 → 409; 50 → 201; сертификат сначала 503,
   затем 200 `CARBON RETIREMENT CERTIFICATE`; чужой → 403.
6. Stats: issued 500, available 450, retired 50.
7. ClickHouse: transferred 100, retired 50 (цепочка queue → job → OLAP).
8. Guard rejection: проект с подложенным в Redis диапазоном → партия
   `rejected` с причиной «overlaps batch foreign-batch`.
9. Mailpit: письма verified, rejected, certificate.

## Опыт использования Arc

**Что получилось.**

- **Python как система записи.** Полный sql-контракт kit'а выдержал реальную
  схему: `insert`, `fetch`, `find` с курсором, `count`, `aggregate`
  (`max(serialEnd)` при выдаче, суммы в stats), `updateWhere` с
  `{inc}/{dec}` и `gte`-условием. Это первый пример, где SQL-владелец —
  Python, а Node только вызывает его по HTTP: `A115` (sql + kv в одном
  сервисе) не задет, потому что kv у Python нет вовсе.
- **Один SQL-писатель.** Гонка миграций #89 не воспроизводится: Ledger —
  единственный сервис с `store: sql`, у него один `PgStore`. Guard и Api
  не трогают Postgres.
- **Три языка на одном проводе.** Node публикует `batch_issue`, Go читает
  сообщение, пополняет `ranges:<project>` через `io.KV` и публикует
  `batch_guard`; Node-джоб применяет вердикт. Формат `{payload, attempts}`
  и `msg:`-конверт совпали, как и обещано в README.
- **Go читает S3.** `BlobGet` в Go-ките работает, но требует префикс
  `objects/` (см. ниже) — сам факт чтения объекта, записанного Node,
  проверен smoke-тестом.
- **Асинхронность без 500.** Сертификат появляется через джоб: клиент
  получает объявленный `503 Unavailable` до готовности и `200` после.
- `check`: **0 ошибок, 24 W012** (у операций нет `examples`); W052 нет,
  потому что у всех трёх сервисов есть тела.

**Чего не хватило (и обходы).**

- **#93 (новый)**: Node-адаптер blob кладёт объект по ключу
  `objects/<key>`, а Go-кит `BlobGet` читает `<key>` без префикса.
  Поэтому guard читает `"objects/" + attestationKey`; в остальном коде
  префикс скрыт. Это ломает обещание «Go-джоб читает объект, который записал
  Node` и заодно симметрию `BlobPut`/`BlobGet` между рантаймами.
- **#94 — закрыт**: `io.actor()` теперь отдаёт `email` из проверенного
  токена. `createProject` не принимает адрес телом: и `ownerId`, и
  `ownerEmail` — из актора, а токен без адреса получает `503 Unavailable`
  вместо письма в никуда. Урок из обхода остался: поле, по которому сервис
  пишет пользователю, нельзя брать из тела — только из проверенной личности.
- **#88 (открыт)**: у Python-кита нет blob, поэтому проверку аттестации
  пришлось отдать Go, а не сделать рядом с системой записи. Как обход это
  даже к лучшему (S3 читает горячий путь на Go), но выбор был вынужденным.
- **Нет транзакции между сущностями (#98).** Погашение — два условных UPDATE
  (holding и `Batch.available`); при провале второго первый компенсируется
  вручную. Хочется `store.tx([...])` или хотя бы несколько `updateWhere`
  в одной транзакции — отдельного issue не заводил, это уже видно как
  ограничение модели.
- **DTO попадают в SQL-чейнджлог (#110).** `ProjectStats`, `BatchView`,
  `HoldingsView`, `ActivityView` получили пустые таблицы в миграциях
  Ledger (`0003_activityview`, `0005_batchview`, `0007_holdingsview`,
  `0010_projectstats`). Не ломает, но мусорит схему; в README Arcod
  сказано, что DTO таблиц не получают — на Python-sql это не так.
- **W012** на каждом ping — как и в остальных примерах, issue не заводил.

**Проверка закрытых issue.** Новых закрытых после прошлой проверки нет:
последний закрытый — #87 (01.12, 18:18 UTC), он уже проверен на `30d128e`.
Чистый worktree не поднимался, переоткрывать нечего; `arcod` на `6040e20`.

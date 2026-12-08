# 082 — Crew Rotation Control

Авиакомпания публикует наряд экипажа. Диспетчер создаёт ротацию: **pairing
приходит из crew desk по HTTP**, ложится в S3, а публикация — цепочка из трёх
рантаймов. **Go** проверяет допуски и duty limits по ростеру из Postgres,
**Python** считает усталость по тому же pairing и пишет CSV, **Node** публикует
наряд (или блокирует его) и рассылает письма экипажу.

Это не «сервис + kv»: **шесть внешних систем**, три рантайма и три фоновых
консьюмера.

## Компоненты

~~~
 dispatcher ── POST /rotations, /assignments, /publish ──► Api (Node)
                                                            │ CrewMember, Qualification
                                                            │ Rotation, Assignment
                                                            │ CrewDesk.pairing (HTTP)
                                                            ▼
                                                   S3 pairings/<id>.json
                                                            │ rotation_validate
                                                            ▼
                                                     Auditor (Go)
                                   StoreFetch rotation + roster из S3
                                   допуски, duty 780, rest 600
                                   LegalityCheck rows, status checked
                                                            │ rotation_checked
                                                            ▼
                                                     Scorer (Python)
                                   pairing + snapshot из S3
                                   fatigue CSV → S3
                                                            │ rotation_scored
                                                            ▼
                                                    finalize (Node)
                               violations > 0 ──► blocked + письма экипажу и ops
                               иначе ──► CrewDesk.publishRoster (HTTP)
                                          ack → published + письма экипажу
~~~

## Компонент → provider

| Компонент | Роль | Provider |
|---|---|---|
| `Api` (Node) | дверь: экипаж, допуски, ротации, публикация, письма | PostgreSQL, Redis (queue + kv), S3, Keycloak, Mailpit, crew desk mock |
| `Auditor` (Go) | допуски и duty limits, строки нарушений, статус `checked` | PostgreSQL, S3, Redis (queue) |
| `Scorer` (Python) | fatigue score и CSV по pairing из S3 | S3, Redis (queue) |
| PostgreSQL | `CrewMember`, `Qualification`, `Rotation`, `Assignment`, `LegalityCheck` + outbox | контейнер `db` |
| Redis | топики `rotation_validate`, `rotation_checked`, `rotation_scored`; `io.claim` от двойной публикации | контейнер `queue` |
| MinIO/S3 | `pairings/<id>.json`, `checks/<id>/input.json`, `reports/<id>.csv` | контейнер `s3` |
| Keycloak | пользователи ann/ben, роли из токена | контейнер `idp` |
| Mailpit | письма «Roster … published / blocked», письмо ops | контейнер `mailpit` |
| Crew desk | pairing по базе и дате, ack наряда | `mocks/crew.mjs` на хосте :9099 |

## API

| Метод | Путь | Что делает |
|---|---|---|
| GET | `/v1/ping` | живость |
| POST | `/v1/crew` | зарегистрировать члена экипажа (201) |
| POST | `/v1/crew/:crewId/qualifications` | добавить rating/medical с датой (201) |
| GET | `/v1/crew/:code` | карточка по коду |
| GET | `/v1/crew/:crewId/qualifications` | допуски члена экипажа |
| POST | `/v1/rotations` | создать ротацию: pairing из crew desk → S3 (201) |
| POST | `/v1/rotations/:id/assignments` | поставить в наряд (201) |
| POST | `/v1/rotations/:id/publish` | запустить цепочку проверки (202) |
| GET | `/v1/rotations/:id` | статус, duty, fatigue, violations, ack |
| GET | `/v1/rotations` | все ротации |
| GET | `/v1/rotations/:id/violations` | строки нарушений от Go |
| GET | `/v1/rotations/:id/report` | fatigue CSV из S3 (`text/csv`) |
| GET | `/v1/stats` | экипаж, ротации, опубликованные, заблокированные |

## Поток

1. `createRotation` идёт в crew desk (`GET /pairings?base=&date=`), считает
   `reportAt = первый вылет − 50 мин`, `releaseAt = последняя посадка + 30 мин`,
   кладёт массив рейсов в `pairings/<id>.json` и пишет `Rotation.status = draft`.
2. `assignCrew` — слот наряда; легальность здесь не решается, только
   существование экипажа и отсутствие дубля (`unique Assignment.(rotationId, crewId)`).
3. `publishRotation` собирает снапшот (`checks/<id>/input.json`): ростер, все
   допуски и duty. `io.claim('publish:<id>', 120)` не даёт двум диспетчерам
   запустить проход дважды. Статус `validating`, топик `rotation_validate`.
4. Go-`audit` читает снапшот и pairing из S3, `StoreFetch('rotation', id)` —
   строку из Postgres. Правила: просроченный medical/typeRating на дату
   начала, duty > 780 мин, rest между рейсами 6–10 ч, меньше `minCrew`.
   Нарушения — строки `LegalityCheck`, статус `checked`, топик
   `rotation_checked`.
5. Python-`fatigue` читает оба объекта, считает
   `score = min(100, duty//10 + рейсы*5 + ночные*8)`, пишет
   `reports/<id>.csv` и публикует `rotation_scored`.
6. Node-`finalize` ставит `published` или `blocked`, вызывает
   `CrewDesk.publishRoster` только для чистого наряда, пишет ack в
   `externalRef` и рассылает письма каждому в наряде; при блокировке — ещё
   письмо ops. Повторная доставка job после смены статуса — no-op.

## Запуск

~~~bash
arcod check
arcod build --impl --port 8096
arcod run --impl --port 8096     # Api :8096, Auditor :8097, Scorer :8098
./smoke.sh                       # PASS в конце; чистит контейнеры и .arcod
arcod run --down --impl
~~~

Смоук поднимает crew desk на :9099 и гоняет: 401 анониму, трёх членов
экипажа (дубль кода → 409), шесть допусков, ротацию SVO с тремя рейсами из
мока (260 block, 990 duty), двойное назначение → 409, публикацию: Go находит
просроченный medical Бена и duty 990 → 2 нарушения, Python даёт 100, наряд
blocked, CSV из S3 со строкой Бена и SUMMARY, crew desk не вызывался. Затем
ротация LED: два рейса, 320 duty, 0 нарушений, score 42, ack ACK-1,
published. Повторная публикация → 409, 3 письма blocked, 2 published, итоги
`3 / 2 / 1 / 1 / 2 / 440`.

## Опыт использования Arc

Что сработало хорошо:

- Три рантайма делят один поток без «главного»: Node не решает легальность,
  Go не шлёт письма, Python не публикует наряд.
- Go читает и S3, и Postgres: `BlobGet` для снапшота и `StoreFetch` /
  `StoreInsert` / `StoreUpdate` для ротации и нарушений. Рекорд-вербы
  работают без SQL-запроса и без миграций в теле.
- `io.claim` — ровно то, что нужно публикации: второй диспетчер получает
  `Conflict`, а не второй проход.
- `external service` с GET-параметрами и POST-телом: `pairing(base,date)`
  уходит query-string, `publishRoster` — JSON; мок отвечает ack.
- Python пишет CSV в S3 и читает то, что записал Node; общий контракт
  `blobGet/blobPut` между рантаймами работает.
- `file: "text/csv"` + `blobGetBytes` отдают байты с правильным content-type.
- `datetime`-параметр принимает `2026-12-01` и нормализуется; ISO-строки из
  SQL и из S3 пришлось один раз привести к ISO в Node — Go сравнивает даты
  лексикографически, и это стоило бы отдельного типа, но работает.

## Чего не хватило

| Пункт | Issue |
|---|---|
| Три SQL-сервиса в одной базе не живут: общий `arcod_migrations` и разные по ширине планы дают `checksum mismatch`; `Scorer` пришлось оставить без `store: sql` | [#110](https://github.com/chubakur/arcod/issues/110) (комментарий с 082) |
| `check` не видит расходящиеся планы миграций SQL-сервисов — 0 ошибок, падение только в рантайме через healthcheck | [#130](https://github.com/chubakur/arcod/issues/130) (новый) |
| Go-рекорд-вербы берут имя таблицы `lower(type)` без snake_case: таблица типа `LegalityCheck` — это `legalitycheck` | [#127](https://github.com/chubakur/arcod/issues/127) (комментарий) |
| Python: `import csv` уже работает, но `io.StringIO` нет — для `csv.writer` нужен свой `_Sink` | [#128](https://github.com/chubakur/arcod/issues/128) (комментарий) |
| Go-хелперы только в файле операции: `helpers.go` без `func op<Name>` отклоняется сборкой | [#129](https://github.com/chubakur/arcod/issues/129) (комментарий) |

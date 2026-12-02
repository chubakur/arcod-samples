# 066 — FlagForge

Система управления фича-флагами и A/B-экспериментами: контроль-план на Node
хранит флаги, варианты, правила и эксперименты в Postgres, публикует снимок
флага одной строкой в Redis и по завершении эксперимента собирает отчёт в S3
и письмо владельцу. Go-сервис — горячий путь оценки: одно чтение снимка,
взвешенный бакет, правило, exposure-событие в очередь. Python-сервис — консьюмер
телеметрии: живые счётчики в Redis и двухпропорциональный z-тест.

Это не «сервис + kv»: три рантайма в одном модуле, шесть внешних систем,
три фоновых консьюмера (Python tally, Node archive, Node finish) и
межсервисный HTTP-вызов при завершении эксперимента.

## Компоненты

```
 create rule/publish        ┌──────────────────────────────┐
──────────────────────────▶│ Api (Node)                   │──▶ Postgres:
 evaluate (hot path)        │  флаги, правила, эксперимент │      Flag, Variant, Rule, Experiment
──────────────────────────▶│  снимок → Redis kv           │──▶ Redis kv: flag:<key>
                            │  архив → ClickHouse          │──▶ ClickHouse: Telemetry
                            │  отчёт → S3, письмо          │──▶ S3, Mailpit, Keycloak
                            └───────┬──────────────▲───────┘
                                    │ exposures    │ telemetry
                                    ▼              │
                            ┌──────────────────────┴───────┐
                            │ Stats (Python)               │──▶ Redis kv:
                            │  dedup, счётчики, z-тест     │      agg:<exp>:<variant>
                            └───────┬──────────────────────┘
                                    │ telemetry
                                    ▼
                            ┌──────────────────────────────┐
                            │ Api.archive (Node job)       │──▶ ClickHouse
                            └──────────────────────────────┘

 evaluate ──▶ Edge (Go): Redis kv flag:<key> ──▶ arcod:q:exposures
 conclude ──▶ arcod:q:conclude ──▶ Api.finish ──▶ StatsApi.summary ──▶ S3 + mail
```

Поток одного показа:

1. `publish` собирает снимок (версия, соль, веса, правила, id эксперимента)
   и кладёт его строкой в `flag:<key>`.
2. `GET /v1/evaluate` на Go читает снимок, выбирает вариант и публикует
   exposure в `exposures`.
3. Python `tally` дедуплицирует по subject, двигает `agg:<exp>:<variant>`
   и перепубликует событие в `telemetry`.
4. Node `archive` дописывает сырое событие в ClickHouse.
5. `conclude` ставит `concluding` и публикует задание; `finish` забирает
   `StatsApi.summary`, пишет CSV в S3, ставит `concluded` и шлёт письмо.

## Компонент → provider

| Компонент | Роль | Provider |
|-----------|------|----------|
| Api (Node) | HTTP, флаги, снимок, архив, завершение, письма, IAM | postgres, redis (kv + queue), s3, clickhouse, keycloak, mailpit |
| Edge (Go) | оценка флага, взвешенный бакет, правило, exposure | redis kv, redis queue |
| Stats (Python) | консьюмер телеметрии, дедуп, счётчики, z-тест | redis kv, redis queue |
| Postgres | Flag, Variant, Rule, Experiment | `db` |
| Redis | снимки флагов, агрегаты, темы `exposures/telemetry/conclude` | `queue` |
| ClickHouse | сырые exposure/conversion для аудита | `clickhouse` |
| MinIO/S3 | CSV-отчёт эксперимента | `s3` |
| Keycloak | логины ann/ben, владелец флага | `idp` |
| Mailpit | письмо о завершении эксперимента | `mailpit` |

Внешних систем шесть: Postgres, Redis, ClickHouse, S3, Keycloak, Mailpit.
Stats — внутренний HTTP-сервис (`StatsApi` → `http://service-stats:3000`),
отдельного контейнера-провайдера не добавляет.

## API

| Метод | Путь | Auth | Что делает |
|-------|------|------|------------|
| POST | `/v1/flags` | да | флаг + варианты control/treatment 50/50 |
| POST | `/v1/flags/:id/variants` | да | вариант с весом; сумма весов ≤ 100 |
| POST | `/v1/flags/:id/rules` | да | правило «атрибут = значение → вариант» |
| POST | `/v1/flags/:id/publish` | да | проверка весов, снимок в Redis, версия +1 |
| GET | `/v1/flags/:key` | да | durable-состояние флага (владелец) |
| POST | `/v1/flags/:id/experiments` | да | запуск эксперимента на live-флаге |
| POST | `/v1/experiments/:id/conversions` | нет | конверсия клиента; вариант проверяется |
| GET | `/v1/experiments/:id` | да | эксперимент и варианты (владелец) |
| GET | `/v1/experiments/:id/telemetry` | да | счётчики из ClickHouse |
| POST | `/v1/experiments/:id/conclude` | да | `concluding` + задание завершения |
| GET | `/v1/experiments/:id/report` | да | CSV из S3, `text/csv; charset=utf-8` |
| GET | `/v1/evaluate?key=&subjectId=&plan=` | нет | решение edge (порт 8097) |
| GET | `/v1/summary/:id` | нет | статистика Python (порт 8098) |
| GET | `/v1/ping` | нет | проба edge и stats |

Ошибки: анонимное создание — 401, чужой флаг — 403, дубликат ключа — 409,
неизвестный вариант в правиле/конверсии — 400/409, неизвестный флаг на edge —
404, повторное завершение — 409.

## Запуск

```bash
# из каталога примера
arcod check
arcod build --impl --port 8096
./smoke.sh                 # check + build + compose up + сценарий, в конце PASS
```

Остановка: `arcod run --down --impl` или
`docker compose -f .arcod/build/docker-compose.yml down -v`.

Порты: Api 8096, Edge 8097, Stats 8098.

`smoke.sh` делает `docker compose build` перед `up`: тег образа не меняется
при правке `impl` (закрытый #25), и без сборки можно поднять прошлое тело.

## Сценарий smoke

1. Анонимное создание → 401; кривой ключ → 400; флаг → 201 с двумя
   вариантами; дубликат ключа → 409.
2. Правило от чужого имени → 403; правило на несуществующий вариант → 400;
   `enterprise → treatment` → 201.
3. Публикация чужим → 403, владельцем → 200, версия 1, `live`.
4. Go-edge: неизвестный флаг → 404; `plan=enterprise` → treatment по правилу;
   тот же subject дважды → тот же вариант; 30 свободных → оба варианта.
5. Эксперимент: чужой → 403; владелец → 201; второй → 409.
6. 40 оценок → exposures; 12 treatment и 4 control subject получают конверсии;
   неизвестный вариант → 409.
7. Python: 40 exposures, 16 конверсий, treatment z≈3.11, `significant: true`.
8. ClickHouse: 40 exposures, 16 конверсий (цепочка edge → Python → Node → OLAP).
9. Завершение: чужой → 403; владелец → 200; состояние `concluded`, победитель
   treatment; повтор → 409.
10. Отчёт: `text/csv`, шапка, `winner,treatment`, `significant,yes`; чужой → 403.
11. Mailpit: письмо «Experiment concluded: Checkout test».
12. Счётчик edge в Redis: `eval:checkout_v2 = 74`.

## Опыт использования Arc

**Что получилось.**

- Три рантайма в одном модуле: Go оценивает, Python считает, Node владеет
  durable-состоянием. `check` — 0 ошибок, 15 предупреждений W012 (нет
  примеров у операций).
- Один Redis — три языка. Node пишет снимок через `io.set` (строка JSON),
  Go читает его `io.KV.Get` и разбирает `encoding/json`; Python читает
  ключ списка вариантов, который записал Node, и Node читает агрегаты
  `"n|c"`, которые записал Python. Кросс-языковой провод #87 закрыт и здесь
  работает в обе стороны.
- ClickHouse: `olapAppend` из Node-задания и `olapSelect` с `count` по
  `groupBy kind` дают точные 40/16; поле `at` объявлено строкой, поэтому
  вопрос #72 с `DateTime64` не задет.
- Внутренний сервис как внешний: `external service StatsApi` →
  `http://service-stats:3000`, `io.remote` в job возвращает `{status, body}`
  (#86 закрыт), и завершение не дублирует z-тест на Node.
- Три консьюмера в одной цепочке тем (Python tally → Node archive) плюс
  отдельная тема завершения — без гонки за одним LIST.

**Чего не хватило (и обходы).**

- **#89 (открыт)**: миграции гоняются не только между двумя SQL-сервисами.
  Здесь SQL-сервис один, но у него два `PgStore` — `entityStore` и
  `outboxStore`; оба вызывают `prepare()` → `applyMigrations` и на первом
  старте иногда ловят
  `duplicate key value violates unique constraint "pg_type_typname_nsp_index"`
  на `CREATE TABLE "rule"`. Сервис выживает повтором, но в лог падает ошибка.
  Комментарий с воспроизведением добавлен в issue. Обход для примера не нужен:
  второй SQL-сервис не заведён специально, чтобы не удваивать гонку.
- **#90 (открыт)**: счётчик edge (`io.KV.Incr("eval:<key>", 1)`) нельзя
  прочитать ни из Go (`KV.Get` смотрит в `msg:`), ни из Node
  (`io.get` — конверт записи). Smoke читает его `redis-cli GET`. Просится
  `counterValue(key)` в китах.
- **#91 (открыт)**: Python-тело не импортирует stdlib, поэтому нет `json`.
  Агрегат хранится строкой `"exposures|conversions"`, а z-тест считает
  `variance ** 0.5` вместо `math.sqrt`. Работает, но это ручной протокол.
- **#92 (открыт)**: Python не может держать `sql + kv` в одном сервисе (A115),
  поэтому статистика живёт в Redis, а не в Postgres. Это осознанный выбор:
  один SQL-писатель и живые счётчики.
- **W012** на каждом `ping`: у служебных проб нет примеров, предупреждение
  шумит в каждом примере. Не заводил issue — это уже принято как норма.

**Проверка закрытых issue.** Новых закрытых после прошлой проверки нет:
последний — #87 (01.12, 18:18 UTC), он уже проверен на `30d128e`. Чистый
worktree не поднимался, переоткрывать нечего.

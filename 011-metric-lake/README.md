# 011 — Metric lake (time-series ingestion)

> **Актуальность (2026-12-02).** Пример переписан на `olap`: сырые измерения
> живут в ClickHouse, а MySQL остался control plane (Batch, Monitor, Alert,
> ExportRec, outbox). `rollup` больше не складывает бакеты — он проверяет
> монитор по данным колонки. Удаление сырых строк — TTL ClickHouse, не `sweep`.

Идея `010` из [IDEAS.md](../IDEAS.md): приём метрик партиями, минутный rollup,
холодный экспорт и retention. Пять внешних точек: MySQL, ClickHouse, Redis,
S3-совместимое хранилище и внешний сервис алертов.

## Что происходит

```
клиент ──POST /v1/metrics/:metric/points──► MetricLake (http)
                                             │ 1. валидация партии (≤120 точек)
                                             │ 2. Batch (metric, idem) — идемпотентность
                                             │ 3. SampleEvent[] → ClickHouse
                                             │ 4. outbox → delayed rollup (1s)
                                             ▼
                                          Redis ──► rollup (тот же сервис)
                                                       │ один range-scan по batchId
                                                       │ max(value) vs Monitor.threshold
                                                       ▼
                                              Alerter (внешний HTTP)  ──POST /v1/alerts──► on-call

GET  /v1/metrics/:metric/series   ──► ClickHouse: строки по минутам → шаг 60/300/900/3600
POST /v1/metrics/:metric/export   ──► ClickHouse → JSONL в S3
GET  /v1/exports/:id              ──► запись + тело из S3
POST /v1/admin/sweep              ──► отчёт о старых строках + удаление Batch
```

`rollup` не пишет `Bucket`: `series` и `stats` читают `SampleEvent` из
ClickHouse и агрегируют по `slot`. Это снимает read-modify-write бакетов и
делает `series` одним range-scan вместо обхода страниц. `rollup` отложен на
секунду, потому что вставка в ClickHouse видна не мгновенно; если строк ещё
нет, job бросает ошибку и уходит в retry, а не помечает партию `rolled`.

## API

| Метод | Путь | Что делает | Ошибки |
|-------|------|------------|--------|
| POST | `/v1/metrics/:metric/points` | партия точек + `idem`; дубль возвращает тот же batch | 400, 409 |
| GET | `/v1/metrics/:metric/series` | строки ClickHouse в `[from,to]`, шаг `step` | 400, 404 |
| GET | `/v1/metrics/:metric/stats` | сводка по всей метрике из ClickHouse | 404 |
| PUT | `/v1/metrics/:metric/monitor` | порог алерта (upsert) | 400, 409 |
| POST | `/v1/metrics/:metric/export` | JSONL минутных строк в S3 | 400, 404 |
| GET | `/v1/exports/:id` | запись экспорта + тело | 404 |
| POST | `/v1/admin/sweep?horizonHours=24` | отчёт о старых строках + удаление Batch | 400 |

Точки принимаются не старше 30 дней и не более чем на 5 минут в будущем —
это защита от «часов в будущем», а не бизнес-правило.

## Компоненты и провайдеры

| Компонент | Роль | Capability | Provider |
|-----------|------|------------|----------|
| `store` | Batch, Monitor, Alert, ExportRec, outbox | `sql` | `mysql` 8.4 |
| `analytics` | сырые `SampleEvent`, range-scan и агрегаты | `olap` | `clickhouse` 24.8 |
| `events` | очередь `rollup` (доставка между процессами) | `queue` | `redis` 7 |
| `archive` | JSONL-экспорты и отчёты retention | `blob` | `s3` |
| `uuid` | идентификаторы | `ids` | local |
| `Alerter` | внешний сервис алертов (в smoke — `mock/alerter.mjs`) | `endpoint` | внешний HTTP |

Внешние системы в `docker-compose`: MySQL, ClickHouse, Redis, S3 и endpoint
алертов (последний поднимает smoke, в compose его нет — это чужой сервис).

## Запуск

```bash
arcod check
arcod build --impl --port 8096
arcod run --impl --port 8096        # mysql + clickhouse + redis + s3
./smoke.sh                          # сборка, старт, HTTP-проверки, PASS
arcod run --down --impl             # остановка
```

`smoke.sh` уважает `ARCOD` (по умолчанию `arcod`) и `PORT` (по умолчанию 8096).
Если `npm link` отстаёт от `origin/main`, укажите свежий чекаут:
`ARCOD="node /path/to/arcod/bin/arcod.mjs" ./smoke.sh`.

Смоук проверяет: health, ingest, идемпотентность по `(metric, idem)`,
range-scan из ClickHouse, агрегаты (count/total/hi/mean), два алерта во
внешний endpoint, шаг 300, экспорт в S3 и чтение обратно, retention-отчёт и
типизированные ошибки 400/404.

## Опыт использования Arc

Что получилось хорошо:

- `olap.append` и `olap.select` с `groupBy`/`metrics` дают time-series без
  SQL-проекции: `count`, `sum`, `min`, `max` считает ClickHouse, а тело
  только раскладывает минуты по шагу.
- `where: { ts: { gte, lte } }` — настоящий range-scan по `DateTime64`, а не
  обход всех бакетов страницами. Это закрывает старый пункт про `find`
  только по равенству.
- TTL колонки (`olap(orderBy: "ts", ttl: 30d)`) — декларативный retention;
  `sweep` больше не притворяется, что удаляет сырые строки.
- `publishLater(topic, message, 1)` развязывает запись в ClickHouse и
  monitor-check: HTTP-ответ не ждёт колонку.
- SQL остаётся только control plane: `Batch`, `Monitor`, `Alert`, `ExportRec`
  и outbox. Один писатель в MySQL, никаких бакетов.

Чего не хватило:

1. **Транзакции между MySQL и ClickHouse нет (#98).** `Batch` и
   `SampleEvent[]` пишутся раздельно: если процесс умрёт между ними, batch
   останется без строк, rollup уйдёт в retry и затем в dead letter.
   Компенсация — ручная.
2. **Нет дедупа на уровне ClickHouse.** `append` at-least-once: повторная
   доставка сообщения или retry тела может записать строку дважды. Здесь
   спасает `unique (metric, idem)` на Batch, но прямые повторы append
   остаются на совести тела.
3. **Нет курсора у `olapSelect`.** `series`/`export` ограничены 10 000
   минутных строк; для года данных нужен cursor или агрегат по шагу в SQL.
4. **Cron у job (#12) закрыт.** Ночной `job retention` (`cron: "0 3 * * *"`)
   исполняет сам рантайм — внешний runner больше не нужен; ручной
   `POST /v1/admin/sweep` остался тем же телом через общий `impl/lib/retention.mjs`.
5. **`olapSql` — escape hatch, а не типизированный шаг.** Шаг 300/900/3600
   считается в теле по минутам; для больших объёмов нужен `intDiv` в SQL
   или параметр `step` у `select`.

Ограничения примера: экспорт грузит до 10 000 минутных строк в память;
TTL ClickHouse фиксирован 30 днями; `sweep`/`retention` считает старые строки,
но не удаляет их — это делает TTL.

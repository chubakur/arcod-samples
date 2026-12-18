# 096 — Cold-chain guard для фармацевтических поставок

Система контроля холодовой цепи: логистическая площадка регистрирует партию
с температурным окном и числом единиц, сенсорные батчи приходят NDJSON в S3,
Go-консьюмер читает каждый батч и сравнивает с окном, Python-консьюмер считает
потери и тяжесть экскурсии, пишет CSV и метрику в ClickHouse, а Node Api —
дверь и единственный писатель SQL: хранит партии, батчи, экскурсии и решения
quality-менеджера, шлёт письма и закрывает лот (release/destroy).

## Компоненты

```
 logistics ──POST /v1/shipments/:id/batches──▶ Api (Node)
                                               │ Batch(queued) + NDJSON в S3
                                               │ reading_batch
                                               ▼
                                         Ingest (Go)
                                               │ читает shipments/<id>.json и
                                               │ readings/<batch>.ndjson из S3
                                               │ checked/<batch>.json
                                               │ batch_checked
                                               ▼
                                         Assessor (Python)
                                               │ assessments/<batch>.json + .csv
                                               │ ColdMetric → ClickHouse
                                               │ assessment_ready
                                               ▼
                                         Api job postAssessment (Node)
                                               │ Batch queued→assessed (фенсинг)
                                               │ Excursion + Shipment state
                                               │ mail Cold-chain alert
                                               ▼
                                         quality: POST /v1/shipments/:id/disposition
                                               │ Disposition + Shipment released/destroyed
                                               │ mail Disposition
                                               ▼
                  PostgreSQL · Redis (cache+queue) · MinIO/S3 · Keycloak · Mailpit · ClickHouse
```

### Компонент → provider

| Компонент | Язык | Provider / внешняя система |
|---|---|---|
| Api | Node.js | PostgreSQL (SQL), Redis (cache + queue), MinIO/S3, Keycloak (identity), Mailpit (mail), ClickHouse (OLAP), локальный ids |
| Ingest | Go | Redis queue, MinIO/S3 |
| Assessor | Python | Redis queue, MinIO/S3, ClickHouse (OLAP) |

Внешние системы (6): PostgreSQL, Redis (cache + queue), MinIO/S3, Keycloak,
Mailpit, ClickHouse. Три рантайма, три фоновых консьюмера
(`reading_batch` → Go, `batch_checked` → Python, `assessment_ready` → Node job).

## Модель

* `Site` — площадка, id = Keycloak subject, email из токена.
* `Shipment` — лот, продукт, окно `minTempX10..maxTempX10` (десятые доли °C),
  `units`, `state` (in_transit → quarantined/clear → released/destroyed),
  `severity` (none/minor/major/critical), `lostUnits`, `batches`.
* `Batch` — батч сенсора: `readings`, `minTempX10`, `maxTempX10`,
  `excursionMinutes`, лимиты, `state` (queued → assessed), `lostUnits`,
  `severity`, ключи `summaryKey`/`csvKey` в S3.
* `Excursion` — строка на батч (`unique batchId`): температуры, минуты вне окна,
  `lostUnits`, `severity`, `reason` (`too_cold`, `too_warm`, `within_range`).
* `Disposition` — одно решение на лот (`unique shipmentId`): release/destroy,
  примечание, кто решил.
* `ColdMetric` (ClickHouse) — метрика ассессмента с `idempotencyKey`.

Правила Assessor: экскурсия >= 120 мин или выход за окно >= 5.0 °C — critical
(теряются все units), >= 30 мин или >= 2.0 °C — major (половина), иначе minor
(десятая часть, минимум 1). Critical-лот нельзя `release`.

## API

| Метод | Путь | Роль | Назначение |
|---|---|---|---|
| GET | `/v1/ping` | — | health |
| POST | `/v1/sites` | logistics | регистрация площадки |
| GET | `/v1/site` | logistics | своя площадка |
| POST | `/v1/shipments` | logistics | создать лот + снимок в S3 |
| GET | `/v1/shipments/:id` | logistics/quality/admin | карточка лота |
| GET | `/v1/shipments` | quality/admin | список лотов |
| POST | `/v1/shipments/:id/batches` | logistics (свой лот) | NDJSON-батч → S3 → очередь |
| GET | `/v1/batches/:id` | logistics/quality/admin | батч и результат |
| GET | `/v1/batches/:id/assessment.csv` | quality/admin | CSV из S3 |
| GET | `/v1/board` | admin | счётчики SQL + ClickHouse |
| POST | `/v1/shipments/:id/disposition` | quality/admin | release/destroy |

## Запуск

```bash
arcod check .
arcod build --impl .
arcod run --impl --port 8095 .   # Api 8095, Ingest 8096, Assessor 8097
./smoke.sh                        # сборка, запуск, HTTP-проверки, PASS
# остановка
arcod run --down --impl .
# или
docker compose -f .arcod/build/docker-compose.yml down -v
```

`smoke.sh` проверяет: аноним 401, чужой/quality createShipment 403, два сайта,
три лота, minor (10 мин / 10 из 100), major (45 мин / 20 из 40), critical
(130 мин / 60 из 60), CSV из S3, 3 письма Cold-chain alert, запрет release
critical, повтор решения 409, 3 письма Disposition, борд 2/3/3/3/3/90/1/1/1,
3 метрики ClickHouse. На чистом компиляторе `fdd75e5` (origin/main):
`check` 0 ошибок (13 W012), `smoke.sh` PASS.

## Опыт использования Arc

* Три рантайма в одном модуле: Node `Api`, Go `Ingest`, Python `Assessor`;
  Go читает S3-объекты, записанные Node, без префиксных обходов (#93 закрыт).
* Python-консьюмер пишет OLAP через `io.olapAppend("ColdMetric", …, {idempotencyKey})`;
  `uses analytics: olap` в Python-сервисе проходит `check` (#150 закрыт).
  `GET /v1/board` читает `ColdMetric` из ClickHouse через Node `io.olapSelect`.
* Очередь типизирована: все поля сообщений совпадают с параметрами job;
  W057 не срабатывает. `io.olapAppend`, `io.blobGet/Put`, `io.queuePublish`
  в Python работают в одном джобе.
* Node обновляет `Batch` только через `updateWhere {id, state:'queued'}`:
  повторная доставка `assessment_ready` не создаёт вторую `Excursion`.
* `io.aggregate`/`io.count` в SQL и `io.olapSelect` в `board` сходятся:
  3 экскурсии, 90 потерянных единиц, 3 метрики.

### На чём построено (возможности Arcod из закрытых issue)

На момент написания примера открытых issue в `arcod` не было: все
перечисленные возможности уже закрыты и доступны в текущем компиляторе,
поэтому раздел фиксирует, какие именно закрытые issue использует сценарий.

| Возможность | Где в примере | Issue |
|---|---|---|
| Python-кит с OLAP (`io.olapAppend`/OLAP-адаптер) | `ColdMetric` пишется из Python, 3 метрики | #150 (fixed) |
| Python-джоб читает S3-объект (blob-кит) | Assessor читает `checked/<batchId>.json` из S3 | #88 (fixed) |
| Go-консьюмер читает blob | Ingest читает `readings/<batchId>.ndjson` из S3 | #76 (fixed) |
| Межъязыковой адрес S3-объекта | Node пишет `readings/...`, Go читает тот же ключ | #93 (fixed) |

Новых issue не требовалось: пробелов в текущем `arcod` пример 096 не выявил.

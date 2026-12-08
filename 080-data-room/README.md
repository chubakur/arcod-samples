# 080 — Data Room

Витрина для сделок M&A: документы комнаты загружаются в S3 потоком, Go-инспектор
читает объект стримом, считает sha256 и ищет маркер, Node фиксирует вердикт и
шлёт письмо, публикация документа — сага из **internal op** (без HTTP-двери),
а выгрузка комнаты превращается в CSV силами Python и модуля `csv`.

Это не «сервис + kv»: **шесть внешних систем**, три рантайма (Node + Go +
Python), **четыре консьюмера** (два Node, один Go, один Python) и потоковое
чтение/запись S3.

## Компоненты

```
                    upload (base64 → bytes, multipart 8 MiB parts)
  client ───────────────► Api (Node) ──── blobPutStream ───► MinIO/S3
                          │  │  │                              ▲
                          │  │  └─ Document, Room, audit row     │ BlobOpen stream
                          │  └──── doc_requested ──► Inspector (Go) ──┐
                          │                                         │ sha256,
                          │  doc_scanned ◄──────────────────────────┘ marker
                          ▼
                   finalize (Node): TTL-счётчик дедупа, письмо
                          │
              publish_requested
                          ▼
        drivePublish (Node, saga) — internal ops:
          seal → certify → announce (websocket + письмо)
                          │
   POST /manifest → export.json в S3 → manifest_requested
                          ▼
                   Indexer (Python) — csv.writer → manifest.csv
                          │
                   manifest_ready → attachManifest (Node) → письмо
```

## Компонент → provider

| Компонент | Роль | Provider |
|---|---|---|
| `Api` (Node) | комнаты, загрузка/скачивание, вердикт, сага публикации, экспорт | PostgreSQL, Redis (kv + queue + stream), S3, ClickHouse, Keycloak, Mailpit |
| `Inspector` (Go) | потоковое чтение объекта, sha256, маркер, запись строки и аудита | S3, PostgreSQL, ClickHouse, Redis (queue) |
| `Indexer` (Python) | CSV-манифест из снапшота комнаты | S3, Redis (queue) |
| PostgreSQL | Room, Document, Certificate, Manifest, Failure + outbox | контейнер `db` |
| Redis | очередь `doc_requested`, `doc_scanned`, `publish_requested`, `manifest_requested`, `manifest_ready`; TTL-счётчики; pub/sub комнат | контейнер `queue` |
| MinIO/S3 | объекты документов, export.json, manifest.csv | контейнер `s3` |
| ClickHouse | `AuditEvent` (uploaded / scanned) | контейнер `olap` |
| Keycloak | ann/ben, роли из токена | контейнер `idp` |
| Mailpit | письма о флаге, публикации и манифесте | контейнер `mailpit` |

## API

| Метод | Путь | Что делает |
|---|---|---|
| GET | `/v1/ping` | живость |
| POST | `/v1/rooms` | создать комнату (201) |
| GET | `/v1/rooms` | комнаты владельца |
| POST | `/v1/rooms/:roomId/documents` | загрузка: base64 в JSON, multipart в S3 (201) |
| GET | `/v1/documents/:documentId` | карточка документа |
| GET | `/v1/documents/:documentId/content` | байты файла |
| POST | `/v1/documents/:documentId/rescan` | повторная инспекция (202) |
| POST | `/v1/documents/:documentId/publish` | запуск саги публикации (202) |
| GET | `/v1/documents/:documentId/certificate` | сертификат с digest |
| POST | `/v1/rooms/:roomId/manifest` | экспорт комнаты в CSV (202) |
| GET | `/v1/rooms/:roomId/manifest` | скачать manifest.csv |
| GET | `/v1/rooms/:roomId/audit` | строки `AuditEvent` из ClickHouse |
| GET | `/v1/stats` | счётчики документов и байт |
| WS | `/ws?topic=room:<id>` | лента комнаты, `?token=` или заголовок |

## Поток

1. `uploadDocument` декодирует base64 в Buffer, считает `io.digest('sha256',
   buffer)` (байты, не строка), стримит объект через `blobPutStream`
   кусками по 256 КиБ (S3 multipart сам режет на 8 MiB), пишет `Document`,
   счётчики комнаты и строку аудита с `idempotencyKey`, затем публикует
   `doc_requested`.
2. `Inspector.scan` открывает объект `BlobOpen`, читает кусками по 64 КиБ,
   считает sha256, ищет `MALWARE`, пишет `Document` Go-рекорд-вербами и
   добавляет `AuditEvent` с тем же ключом идемпотентности, публикует вердикт.
3. `Api.finalize` берёт `io.counter('scan:<id>', 1, 900)`: повторная доставка
   видит счётчик > 1 и выходит; первый раз ставит `clean`/`flagged`,
   сверяет digest Node и Go и пишет письмо при флаге.
4. `publishDocument` публикует `publish_requested`; job-сага
   `publish_document` вызывает `internal op` `sealDocument`,
   `certifyDocument` (строка `Certificate`), `announceDocument`
   (`live.publish` + письмо). Компенсации снимают сертификат и печать.
5. `requestManifest` кладёт `export.json` в S3; Python читает его,
   пишет CSV через `csv.writer` и публикует `manifest_ready`; Node
   сохраняет `Manifest` и шлёт письмо.

## Запуск

```bash
arcod check
arcod build --impl --port 8090
arcod run --impl --port 8090     # Api :8090, Inspector :8091, Indexer :8092
./smoke.sh                       # PASS в конце; чистит контейнеры и .arcod
arcod run --down --impl
```

Смоук гоняет: 401 анониму, комнату, документ с маркером (флаг + письмо),
8.5 MiB бинарный объект в 11.9 MB JSON (multipart), сверку sha256 файла,
ответа и Go-инспектора, байт-в-байт скачивание, повторную инспекцию без
второго письма, сагу с сертификатом, websocket `?token=`, CSV с кавычками и
итоговые счётчики.

## Опыт использования Arc

Что сработало хорошо:

- `bytes(max: 16mb)` на **первом** параметре поднял лимит тела именно этой
  операции: 11.9 MB JSON прошёл, остальные маршруты остались на 64 КиБ. Цена
  обхода — #115: байтовый параметр обязан быть первым.
- `blobPutStream`/`blobReadStream` (Node) и `BlobOpen` (Go) дали настоящий
  поток: объект 8.5 MiB ушёл multipart-ом и вернулся байт-в-байт.
- `io.digest('sha256', Buffer)` совпал с `shasum` на бинарных данных,
  включая 0xFF — строковое приведение больше не портит байты.
- `internal op` + сага: шаги публикации не имеют маршрута, но их тела
  вызываются в процессе; `Certificate` — наблюдаемый итог.
- `io.counter(key, 1, 900)` — TTL-маркер дедупа: повторная доставка вердикта
  не отправила второе письмо.
- Python `import csv` прошёл sandbox, кавычки и запятые в заголовке
  экранированы правильно.
- Go-кит после #96/#117 умеет `BlobOpen`, рекорд-вербы и `OlapAppend`;
  один Go-сервис пишет строку в ту же таблицу, что Node.

## Чего не хватило

| Пункт | Issue |
|---|---|
| `bytes(max:)` работает, только если байтовый параметр — **первый**; с `roomId` первым тело снова режется на 64 КиБ | [#115](https://github.com/chubakur/arcod/issues/115) (переоткрыт) |
| Go-рекорд-вербы берут имя типа как quoted identifier: `StoreUpdate("Document", …)` → `relation "Document" does not exist`, работает только `"document"` | [#127](https://github.com/chubakur/arcod/issues/127) |
| `OlapAppend(..., idempotencyKey)` шлёт `insert_deduplication_token`, но таблица — обычный `MergeTree`, и ClickHouse не дедуплицирует: три rescan дали три строки | [#118](https://github.com/chubakur/arcod/issues/118) (переоткрыт) |
| Python-тело не может импортировать `io`/`StringIO`: `csv.writer` требует объект с `write`, пришлось писать класс-`_Sink` | [#128](https://github.com/chubakur/arcod/issues/128) |
| Сага и `internal op` доступны только Node-сервису; Go/Python шаг саги не написать (A140) | [#121](https://github.com/chubakur/arcod/issues/121) |
| Ответ-файл собирается в памяти: стрима на отдачу нет, `blobReadStream` копится в Buffer перед ответом | [#119](https://github.com/chubakur/arcod/issues/119) |
| Тело запроса несёт файл целиком (base64 +33 %); для больших объектов нужен presigned upload | [#97](https://github.com/chubakur/arcod/issues/97) |

# 078 — Backup Vault

Инкрементальный сервис резервных копий: пользователь загружает текстовый снимок,
Go-чанкер режет его на content-addressed блоки, Python проверяет каждый блок
обратным чтением из S3, Node хранит метаданные, собирает restore из блоков и
сверяет sha256 всего файла.

Это не «сервис + kv»: здесь пять внешних систем, три рантайма, два фоновых
консьюмера и восстановление, которое скачивается байтами.

## Компоненты

```
                 ┌──────────────────────────────┐
  client ──────► │ Api (Node)                   │
                 │ sources, snapshots, restores │
                 │ Postgres · Redis · S3 · mail │
                 └───────┬───────────────▲──────┘
                         │ queue         │ snapshot_verified
                         ▼               │
                 ┌───────────────────────┴──────┐
                 │ Chunker (Go)                 │
                 │ 8 KiB chunks, sha256, dedup  │
                 │ S3 · Redis counters · queue  │
                 └───────────────┬──────────────┘
                                 │ snapshot_chunked
                                 ▼
                 ┌──────────────────────────────┐
                 │ Verifier (Python)            │
                 │ rereads every chunk, hashlib │
                 │ S3 · queue                   │
                 └──────────────────────────────┘

  Restore: Api job reads manifest + chunks from S3, concatenates, checks the
  whole-file digest, writes restores/<id>.bin and emails the owner.
```

### Компонент → provider

| Компонент | Что делает | Provider |
|---|---|---|
| `Api` (Node) | дверь, SQL-метаданные, restore, письма | `sql` → postgres, `kv`/`queue` → redis, `blob` → s3, `identity` → keycloak, `mail` → mailpit, `hash`/`ids` → local |
| `Chunker` (Go) | режет объект, считает sha256, не пишет повторные блоки | `blob` → s3, `kv` → redis (счётчик), `queue` → redis, `hash` → local |
| `Verifier` (Python) | перечитывает блоки, проверяет hashlib, пишет отчёт | `blob` → s3, `queue` → redis |
| Postgres | источники, снимки, restore | контейнер `db` |
| Redis | очередь `snapshot_requested`, `snapshot_chunked`, `snapshot_verified`, `restore_requested`; счётчик записей блоков | контейнер `queue` |
| MinIO/S3 | исходники, блоки, манифесты, отчёты, восстановленные файлы | контейнер `s3` |
| Keycloak | пользователь и email владельца | контейнер `idp` |
| Mailpit | письма «снимок проверен» и «restore готов» | контейнер `mailpit` |

Внешних систем — **5**: PostgreSQL, Redis, S3, Keycloak, Mailpit. Плюс
локальные `hash`/`ids`.

## Как устроен снимок

1. `POST /v1/sources/:sourceId/snapshots` принимает `{ "content": "..." }`.
   API пишет объект в `sources/<sourceId>/<snapshotId>.txt`, считает sha256
   всего текста и кладёт строку `Snapshot` со статусом `queued`.
2. Сообщение `snapshot_requested` несёт только ключи, размер и digest — не
   сами байты.
3. `Chunker` читает объект из S3, режет по 8 КиБ, для каждого блока считает
   `sha256`, проверяет `blobStat` и пишет только отсутствующие:
   `chunks/<2 hex>/<sha256>`. Манифест — `manifests/<snapshotId>.json`.
   В сообщение `snapshot_chunked` уходят `storedBytes` (новые байты) и
   `savedBytes` (сколько не пришлось писать).
4. `Verifier` читает манифест, заново скачивает **каждый** блок, считает
   `hashlib.sha256` и сравнивает с манифестом. Отчёт —
   `reports/<snapshotId>.json`; вердикт уходит в `snapshot_verified`.
5. `Api.finalizeSnapshot` записывает `phase=verified|failed`, число блоков,
   `storedBytes`, `savedBytes`, `manifestKey`, `reportKey` и отправляет письмо.
6. `POST /v1/snapshots/:id/restores` создаёт `Restore` и публикует
   `restore_requested`. Джоба `restoreObject` собирает блоки в порядке
   манифеста, проверяет sha256 целого файла и только потом пишет
   `restores/<restoreId>.bin`.
7. `GET /v1/restores/:id/download` отдаёт байты с `application/octet-stream`.

Повторный снимок с одной изменённой строкой переиспользует все блоки, кроме
одного. В smoke это видно числами: 50 990 байт, 7 блоков; второй снимок пишет
8 192 байта и экономит 42 798.

## API

| Метод | Путь | Что |
|---|---|---|
| `GET` | `/v1/ping` | health без авторизации |
| `POST` | `/v1/sources` | создать источник, `{name, description}` |
| `GET` | `/v1/sources` | свои источники |
| `POST` | `/v1/sources/:sourceId/snapshots` | загрузить текст, `{content}`; 202 |
| `GET` | `/v1/snapshots/:snapshotId` | статус, блоки, экономия, digest |
| `GET` | `/v1/snapshots?sourceId=...` | история источника |
| `POST` | `/v1/snapshots/:snapshotId/restores` | запросить restore; 202 |
| `GET` | `/v1/restores/:restoreId` | статус restore |
| `GET` | `/v1/restores/:restoreId/download` | байты восстановленного файла |
| `GET` | `/v1/stats` | `sources/snapshots/verified/storedBytes/savedBytes/dedupPercent` |

Все операции, кроме `ping`, требуют `Authorization: Bearer <token>`; владелец
берётся из `io.actor()`, тело запроса не может назначить чужой email.

## Запуск

```bash
cd 078-backup-vault
arcod check
arcod build --impl --port 8098
arcod run --impl --port 8098
# Api :8098, Chunker :8099, Verifier :8100
```

Остановка:

```bash
arcod run --down --impl
# или
docker compose -f .arcod/build/docker-compose.yml down -v
```

Smoke сам поднимает чистый стек, прогоняет загрузку, два снимка, статистику,
restore и сравнение байтов, затем всё гасит:

```bash
./smoke.sh
```

Ожидаемый хвост:

```
verified: 7 chunks, 50990 bytes stored, 0 saved
second: 8192 stored, 42798 saved by dedup
verified=2 stored=59182 saved=42798 dedup=42%
sha256 f2536c... matches the original
messages: 4
PASS: 3 runtimes, 5 systems, 2 consumers, dedup and byte-exact restore
```

## Опыт использования Arc

**Что сработало хорошо**

* Три рантайма в одном модуле собираются без ручной склейки: Node-дверь,
  Go-чанкер и Python-верификатор делят один Redis и один S3.
* `files.getBytes`/`files.putBytes` и `blobStat` дают настоящий
  content-addressed слой: Go пишет блок, Python читает его обратно, Node
  собирает restore.
* `hashes.digest` одинаково доступен в Node и Go; Python использует
  `hashlib` из stdlib. Один и тот же sha256 на всех трёх языках.
* `queuePublish` + job с параметрами — сообщение остаётся маленьким, байты
  едут через S3.
* `file: "application/octet-stream", "restore.bin"` отдаёт скачивание без
  base64-обёртки.

**Чего не хватило**

* **Лимит тела 64 КиБ (#115).** Объявленный `bytes(min: 1, max: 1mb)`
  игнорируется, если операция не называется `create`: в сгенерированном
  сервисе `maxBody: 65536`. Снимок в 176 КБ получал 400. Пришлось держать
  smoke-файл под 64 КиБ и уменьшить блок до 8 КиБ, чтобы блоков было много.
  Для реального backup это блокер: нужен лимит на операцию, а не глобальные
  64 КиБ.
* **Бинарный digest (#116).** `io.digest` в Node делает
  `String(Buffer)`, поэтому sha256 произвольных байтов посчитать нельзя.
  Проект честно ограничен текстовыми снимками (ledger-дампы); для бинарных
  нужен `digestBytes`.
* **Python job видит только объявленные параметры.** Поля `storedBytes` и
  `savedBytes`, добавленные Go в сообщение, не доходили до тела, пока не были
  добавлены в сигнатуру job. Это соответствует документации, но легко
  потерять данные молча; в README это отмечено как правило.
* **Go-кит уже, чем Node (#117).** В этом сервисе хватило `blob`+`kv`+`queue`+
  `hash`, но entity-SQL, OLAP и mail в Go недоступны: SQL — только
  kv-фасад и `PG.Query`. Для чанкера это не проблема; для «Go пишет
  метаданные» пришлось бы возвращаться в Node.
* **Restore — это склейка в памяти (#119).** Для больших объектов нужно потоковое
  чтение; `io` не даёт stream-чтения из S3, поэтому текущий пример ограничен
  разумным размером текстового снимка.

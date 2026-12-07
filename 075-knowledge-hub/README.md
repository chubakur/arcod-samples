# 075 — Knowledge Hub

Семантическая база знаний: документ попадает в S3, Python режет его на
перекрывающиеся окна, Node считает эмбеддинги через OpenAI-совместимую модель
и складывает векторы в Postgres, Go проверяет чанки на секреты, а поиск
ранжирует их косинусом. Вопрос можно задать модели вместе с найденными
источниками — ответ возвращается с цитатами. Три рантайма (Node, Go, Python),
пять внешних систем и четыре фоновых задания.

Это не «сервис + kv»: документ проходит через объектное хранилище, очередь,
два независимых консьюмера, SQL-таблицу векторов, модель и почту.

## Компоненты

| Компонент | Роль | Provider |
|-----------|------|----------|
| Hub (Node) | HTTP-дверь и единственный SQL-писатель: пространства, документы, чанки, журнал поиска, ответы с цитатами; консьюмеры `indexChunks` и `finalizeScan` | postgres, redis (kv + queue), s3, openai-compatible llm, mailpit, local (hash, ids) |
| Chunker (Python) | Консьюмер `doc_stored`: читает исходник из S3, режет на окна по 40 слов с перекрытием 10, пишет `chunks/<documentId>.json`, публикует `doc_chunked` и `doc_scan`; считает SHA-256 | s3, redis (queue), local (hash) |
| Guard (Go) | Консьюмер `doc_scan`: читает файл чанков из S3, ищет приватные ключи, AWS-ключи, `password=/secret=` и 13–19-значные номероподобные последовательности, пишет отчёт и публикует вердикт | s3, redis (queue) |
| Postgres | `Space`, `Document`, `Chunk` (вектор в JSONB), `SearchLog`, outbox | `sql` |
| Redis | очередь `doc_stored`, `doc_chunked`, `doc_scan`, `doc_scanned`; кэш пространства (kv) | `kv`, `queue` |
| MinIO/S3 | `docs/<space>/<doc>.txt`, `chunks/<doc>.json`, `scan/<doc>.json` | `blob` |
| Model | OpenAI-совместимый `/v1/embeddings` и `/v1/chat/completions`; в smoke — детерминированный мок на :9099 | `llm` |
| Mailpit | письмо о создании пространства и письмо при флаге документа | `mail` |

Внешних систем пять: Postgres, Redis, MinIO/S3, модель и Mailpit. Фоновых
заданий четыре: Python `chunk`, Node `indexChunks` и `finalizeScan`, Go `scan`.

```
 POST /v1/documents ──▶ Hub (Node) ── docs/…txt ──▶ S3
                              │  Document(stored)
                              └── doc_stored ──▶ Redis ──▶ Chunker (Python)
                                                              │ reads docs/, writes chunks/
                                                              ├── doc_chunked ──▶ Hub.indexChunks
                                                              │                     │ embed(batch)
                                                              │                     ▼
                                                              │                  Chunk(JSONB) + Document(indexed)
                                                              └── doc_scan ─────▶ Guard (Go)
                                                                                    │ reads chunks/, writes scan/
                                                                                    └── doc_scanned ──▶ Hub.finalizeScan

 POST /v1/search ──▶ embed(query) ──▶ cosine over Chunk(space) ──▶ hits + SearchLog
 POST /v1/ask    ──▶ same hits ──▶ chat(system + sources) ──▶ answer + citations
```

## Модель

- `createSpace` заводит пространство и ключ `kb_…`; в демо это открытая
  операция, в реальном контуре её закрывает IAM. Ключ уникален, повтор
  теоретически даёт 409.
- `uploadDocument` кладёт текст в `docs/<space>/<doc>.txt`, считает SHA-256
  через `hash.digest`, пишет строку `Document(phase=stored,
  scanPhase=pending)` и публикует только указатель. Очередь не носит тело
  документа.
- Python `chunk` читает объект через `blobGet`, режет на окна по 40 слов
  (шаг 30, перекрытие 10), пишет `chunks/<doc>.json` и публикует два
  указателя: `doc_chunked` для индексации и `doc_scan` для проверки.
- Node `indexChunks` читает файл чанков, делает **один** `model.embed` на
  весь документ, вставляет `Chunk` с детерминированным id
  `<documentId>:<ordinal>` и переводит документ в `indexed`. Повтор задания
  перезаписывает те же строки.
- Go `scan` читает тот же файл чанков, ищет приватные ключи, `AKIA…`,
  `password=`/`secret=` и 13–19-значные последовательности, пишет
  `scan/<doc>.json` и публикует `doc_scanned` с вердиктом.
- Node `finalizeScan` записывает `scanPhase`, `scanRisk`, `scanFindings`,
  `scanKey`; при `flagged` шлёт письмо владельцу пространства.
- `search` встраивает запрос той же моделью, читает чанки пространства
  (до 5000 строк, страницами по 500), считает косинус и возвращает топ-K.
  Это точный скан, а не ANN: ответ честно сообщает `scanned` и `tookMs`.
- `ask` делает тот же поиск, передаёт хиты в `model.chat` как
  пронумерованные источники и возвращает ответ плюс цитаты и `usage`.
  Если хитов нет, модель не вызывается и ответ говорит об этом.
- `spaceStats` считает документы, проиндексированные, чанки, запросы и
  флаги через `store.count`; денормализованные поля `Space` не используются
  как источник истины.

## API

| Метод | Путь | Успех | Ошибки |
|-------|------|-------|--------|
| POST | `/v1/spaces` | 201 | 400 Invalid, 409 Conflict |
| POST | `/v1/documents` | 202 | 400 Invalid, 404 NotFound, 503 Unavailable |
| GET | `/v1/documents/:documentId` | 200 | 404 NotFound |
| GET | `/v1/spaces/:spaceId/documents` | 200 | 404 NotFound |
| POST | `/v1/search` | 200 | 400 Invalid, 404 NotFound, 503 Unavailable |
| POST | `/v1/ask` | 200 | 400 Invalid, 404 NotFound, 503 Unavailable |
| GET | `/v1/spaces/:spaceId/stats` | 200 | 404 NotFound |
| GET | `/v1/ping` (Chunker, Guard) | 200 | — |

Очереди: `doc_stored` (Hub → Python), `doc_chunked` (Python → Hub),
`doc_scan` (Python → Go), `doc_scanned` (Go → Hub).

## Запуск

```bash
arcod check                  # 0 ошибок, W012 на пробы
arcod build --impl --port 8101
./smoke.sh                   # mock + compose + сценарий, PASS
```

Порты: Hub 8101, Chunker 8102, Guard 8103, мок модели 9099. Остановка:
`arcod run --down --impl` или
`docker compose -f .arcod/build/docker-compose.yml down -v`.

Smoke поднимает детерминированный мок `mocks/upstream.mjs` (эмбеддинги и
chat), заводит пространство, загружает три документа (два чистых и один с
ключом/картой), ждёт `indexed` + вердикт, проверяет чанки и SHA-256,
статистику, список документов, семантический поиск (верхний хит — документ
про векторную БД), 400/404, ответ с тремя цитатами и usage, вызовы модели и
два письма. В конце — `PASS`.

## Опыт использования Arc

**Что хорошо легло.**

- Три рантайма на одном контракте: Python читает S3 и публикует два
  указателя, Go читает тот же объект и публикует вердикт, Node считает
  эмбеддинги и отвечает по HTTP. `io.blobGet`/`BlobGetBytes` понимают один
  и тот же ключ без префиксов — #93 действительно закрыт.
- `list<float>` в сущности на `sql` отображается в `JSONB` и возвращается
  из `io.find` массивом чисел. Вектор можно хранить рядом с текстом, без
  отдельного vector-провайдера.
- `llm` с `dim: 16` — хороший контракт: ширина проверяется на входе, а
  `model.embed` принимает и строку, и список, поэтому один вызов закрывает
  весь документ.
- `io.chat` возвращает `{content, model, usage: {prompt, completion, total}}`;
  `usage` можно писать в ответ и считать бюджет, не парся текст.
- `hash.digest('sha256', text)` работает и в Node, и в Python; один и тот же
  SHA-256 проверяется в smoke.
- Разные топики для индексации и скана позволили не полагаться на
  несколько консьюмеров одного топика: Python публикует два указателя, и
  каждый рантайм читает свой.

**Чего не хватило.**

- **#96 — LLM есть только у Node.** Python-чанкер и Go-гард не могут ни
  посчитать эмбеддинг, ни вызвать чат. Гард поэтому лексический, а не
  семантический; в README это ограничение, не баг примера.
- **#112 — в Go-теле нет `regexp`.** Allowlist импортов содержит json,
  errors, fmt, sort, strconv, strings, time. Для content guard это заметно:
  приватный ключ, AWS-ключ и номер карты пришлось искать вручную
  (`strings.Contains` + счётчик цифр). `regexp` — чистый stdlib и не нарушает
  sandbox, его стоит добавить.
- **Нет ANN/vector-провайдера (#124).** Поиск — точный косинус по строкам
  пространства, до 5000 чанков. Для демо это честно и предсказуемо, для
  продакшена нужен pgvector/специализированный индекс; в спеке такого
  capability нет.
- **Нет батчевого `embed` с лимитом.** Один документ — один вызов, но
  `text` ограничен 200 КБ; для больших PDF понадобится нарезка до вызова и
  лимит на размер батча.
- **Журнал поиска растёт без retention.** `SearchLog` — обычная таблица;
  TTL есть только у kv. Для аналитики нужен отдельный rollup/retention.
- **Нет `store.find` по вложенному JSONB-полю.** Вектор нельзя отфильтровать
  или отсортировать в SQL, поэтому ранжирование целиком в теле. Это
  ожидаемо для JSONB, но для больших пространств — узкое место.

Наблюдения без issue:

- В smoke модель отвечает детерминированно; это проверка шва
  «спека → embed/chat → HTTP → SQL», а не качества модели.
- Python-чанкер режет по словам, а не по токенам; для реальной модели
  границы лучше считать токенайзером.
- `Document.bytes` — длина строки в символах, не байтах; для UTF-8 это
  разные числа. В примере поле только для отображения.

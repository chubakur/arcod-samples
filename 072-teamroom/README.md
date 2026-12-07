# 072 — TeamRoom

Комнаты для совместной работы: участники, приглашения письмом, комментарии,
живое присутствие, вложения в S3, архив комнаты и дайджест активности.
Три рантайма (Node, Go, Python), семь провайдеров и пять внешних систем.
Postgres — система записи (единственный писатель — Node), Redis держит очередь,
счётчики и websocket pub/sub, MinIO — вложения и архив, Keycloak — личности,
Mailpit — приглашения и уведомления.

## Компоненты

| Компонент | Роль | Provider |
|-----------|------|----------|
| Api (Node) | HTTP-дверь: комнаты, приглашения, участники, комментарии, присутствие, вложения, запрос архива и дайджеста, websocket-события | postgres, redis (queue + kv + stream), s3, mailpit, keycloak, local (hash, ids) |
| Archiver (Go) | Консьюмер `room_archived`: SHA-256 markdown, объект в S3, сообщение `archive_ready` | s3, redis (queue), local (hash) |
| Tally (Python) | Два консьюмера: `activity_recorded` двигает счётчики комнаты, `digest_requested` собирает текст дайджеста и публикует `digest_ready` | redis (kv + queue) |
| Postgres | `Room`, `Member`, `Invite`, `Comment`, `Attachment`, `Presence` | `sql` |
| Redis | очереди `room_archived`, `archive_ready`, `activity_recorded`, `digest_requested`, `digest_ready`; счётчики `tally:*`; pub/sub комнат | `queue`, `kv`, `stream` |
| MinIO | вложения `attachments/<room>/<id>`, архив `archives/<room>.md` | `blob` |
| Keycloak | пользователи ann/ben/cat/dan/ops, клиент `arcod-web` | `identity` |
| Mailpit | приглашение с одноразовым кодом, письмо об архиве, дайджест | `mail` |

Внешних систем пять: Postgres, Redis, MinIO, Keycloak, Mailpit. Фоновых
консьюмеров четыре: Go `archive`, Python `tally` и `digest`, Node
`finalizeArchive` и `sendDigest` (последние два — тоже задания очереди).

```
                 invite / join        ┌──────────┐
 ann ──────────▶ Api (Node) ────────▶ │ Mailpit  │
 ben ──────────▶   │  │  │            └──────────┘
                   │  │  └── sql ───▶ Postgres
        stream ────┘  │
       (room:<id>)    ├── queue ───▶ Redis ──▶ Tally (Python)
                      │                  ▲         │ digest_ready
                      │                  │         ▼
                      └── room_archived ─┘   sendDigest (Node) ──▶ Mailpit
                                │
                                ▼
                         Archiver (Go) ── s3 ──▶ archives/<id>.md
                                │
                                └── archive_ready ──▶ finalizeArchive (Node)
```

## Модель

- Комната рождается `open`; владелец — вызывающий из токена, его адрес тоже
  из токена (`io.actor()`). `slug` уникален.
- Приглашение — строка `Invite` с одноразовым кодом; код уходит только
  письмом. `join` требует совпадения адреса токена и кода, второй `join`
  идемпотентен и возвращает ту же строку `Member`.
- Комментарий доступен владельцу и участникам. Число упоминаний считается по
  `@token` в тексте, увеличивает `Room.commentCount` и публикует
  `activity_recorded`. Событие `{type:"comment"}` уходит в websocket-топик
  `room:<id>`.
- Вложение — текст в S3 (`blobPut`), метаданные в `Attachment`; скачивание
  отдаёт байты с `content-type: text/plain` и проверяет членство.
- Присутствие — строка `Presence` с окном 120 секунд; `heartbeat` продлевает
  её и публикует `{type:"presence", online, users}`.
- Архив: владелец переводит комнату в `archiving`, API собирает markdown из
  строк и кладёт его в сообщение `room_archived`. Go считает SHA-256, пишет
  объект и отвечает `archive_ready`; Node-задание ставит `archived`, ключ,
  хеш и шлёт письмо.
- Дайджест: API публикует `digest_requested`; Python читает свои счётчики
  (комментарии, упоминания, вложения), собирает текст и публикует
  `digest_ready`; Node-задание сохраняет текст в `Room.digest` и шлёт письмо.

## API

| Метод | Путь | Успех | Ошибки |
|-------|------|-------|--------|
| GET | `/v1/ping` | 200 | — |
| POST | `/v1/rooms` | 201 | 400 Invalid, 401 Unauthorized, 409 Conflict |
| GET | `/v1/rooms/:roomId` | 200 | 401, 403 Forbidden, 404 NotFound |
| POST | `/v1/rooms/:roomId/invites` | 200 | 400, 401, 403, 404, 409 |
| POST | `/v1/rooms/:roomId/join` | 201 | 400, 401, 403, 404, 409 |
| POST | `/v1/rooms/:roomId/comments` | 201 | 400, 401, 403, 404 |
| POST | `/v1/rooms/:roomId/attachments` | 201 | 400, 401, 403, 404 |
| GET | `/v1/rooms/:roomId/attachments/:attachmentId` | 200 | 401, 403, 404 |
| POST | `/v1/rooms/:roomId/presence` | 200 | 401, 403, 404 |
| GET | `/v1/rooms/:roomId/presence` | 200 | 401, 403, 404 |
| POST | `/v1/rooms/:roomId/archive` | 202 | 401, 403, 404, 409 |
| GET | `/v1/rooms/:roomId/archive` | 200 | 401, 403, 404, 503 Unavailable |
| POST | `/v1/rooms/:roomId/digest` | 202 | 401, 403, 404 |
| GET | `/v1/stats` | 200 | — |
| GET | `/v1/ping` (Archiver, Tally) | 200 | — |

Websocket: `ws://localhost:8096/ws?topic=room:<roomId>`. Первое сообщение —
`{"type":"ready"}`, далее `comment`, `attachment`, `presence`.

## Запуск

```bash
arcod check                  # 0 ошибок, W012 на пробы
arcod build --impl --port 8096
./smoke.sh                   # compose + сценарий, PASS
```

Порты: Api 8096, Archiver 8097, Tally 8098. Остановка:
`arcod run --down --impl` или
`docker compose -f .arcod/build/docker-compose.yml down -v`.

Что проверяет smoke: анонимный отказ, создание и дубликат slug, чужой
комментарий, приглашение и код из письма, неверный и верный `join`,
идемпотентность, websocket-подписка и живое событие, вложение из S3 и обратно,
присутствие двух пользователей, архив Go-воркером, markdown-снимок и хеш,
письмо об архиве, дайджест Python с counters `comments=1 mentions=2
attachments=1`, письмо с дайджестом, статистику, отказ после заморозки, 404,
пустой dead letter.

## Опыт использования Arc

**Что хорошо легло.**

- Мультиязычность: Node владеет SQL и письмами, Go считает SHA-256 и пишет
  объект, Python держит счётчики и собирает дайджест. Очередь Redis — один
  конверт для всех трёх; `queuePublish` и `publish` больше не расходятся
  (#95 закрыт).
- `stream` и `queue` на одном Redis: три алиаса (`counters`, `events`,
  `live`) с одним `redis(host: "queue")` дают один контейнер, а
  websocket-топик работает на том же порту, что и HTTP.
- `blob`: Node пишет `attachments/...`, Go пишет `archives/...`, Node читает
  оба ключа без префикса — единый контракт ключей (#93) виден на живой паре.
- `identity`: `auth op` сам отвечает 401 анонимному, `io.actor()` отдаёт и
  subject, и email; отдельная таблица аккаунтов не понадобилась.
- `file:` отдаёт markdown и текст байтами, а не JSON-обёрткой (#53).
- `io.counter(key, 0)` в Python читает текущее значение сырого счётчика —
  этого хватает, чтобы дайджест не зависел от SQL.

**Чего не хватило.**

- **#105** — websocket-топик не знает личности: `/ws?topic=room:<id>`
  принимает любого, кто знает id комнаты, и отдаёт текст комментариев и
  список присутствующих. `auth op` защищает HTTP, но рукопожатие stream
  не проверяет токен и не спрашивает, можно ли слушать этот топик. В примере
  это ограничение описано, а не закрыто.
- **Наблюдение без issue.** Keycloak-пользователь `ann` приходит из
  `preferred_username` как `ann`, а не как `Ann` из `firstName`; для
  отображаемого имени в теле пришлось бы брать его из запроса.
- **Наблюдение (#87, #90).** Python `io.get/set` живут под `msg:`, а
  `io.counter` — по сырому ключу (как в 071). Дайджест поэтому читает
  счётчики только через `counter(key, 0)`; «прочитать запись» и «прочитать
  счётчик» — разные методы.
- **Наблюдение без issue.** Вложение в этом примере текстовое: JSON-контракт
  не имеет входного `bytes`, поэтому бинарный файл пришлось бы кодировать
  base64. `blobPutBytes` в рантайме есть (#48), но из тела операции его
  удобно звать только для сгенерированных байтов.

## Ограничения

- Присутствие — окно 120 секунд; просроченные строки не удаляются, только
  фильтруются. Отдельной уборки нет.
- Приглашение нельзя отозвать; код живёт до первого использования.
- Комментарии не редактируются и не удаляются, истории версий нет.
- Архив — снимок на момент запроса; комната после `archived` не принимает
  комментарии и вложения, но присутствие и чтение работают.
- Дайджест считает только события, прошедшие через очередь; прямые вставки в
  SQL в обход API в счётчики не попадут.
- Один экземпляр каждого сервиса; `bind live -> redis` уже готов к нескольким
  репликам, но smoke поднимает по одной.

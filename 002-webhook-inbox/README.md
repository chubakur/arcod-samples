# 002 — Webhook Inbox

Приём вебхуков от внешних сервисов: идемпотентность по ключу отправителя,
асинхронная доставка подписчику через очередь, повторы и dead-letter,
ручная повторная доставка.

## Что умеет

- `POST /v1/hooks/:source` — принять событие. Тело: `key` (ключ
  идемпотентности), `eventType`, `payload` (строка, обычно JSON) и
  необязательный `failFirst` — сколько первых попыток доставки «сломать»
  (для демонстрации повторов). Повтор с той же парой `(source, key)`
  возвращает то же событие с `duplicate: true` и не публикует его заново.
- `GET /v1/events/:id` — событие: статус, число попыток, время доставки.
- `GET /v1/events?source=&status=&limit=` — список, свежие сверху.
- `POST /v1/events/:id/redeliver` — ручная повторная доставка: счётчик
  попыток и «поломка» сбрасываются, событие снова уходит в очередь.
- `GET /v1/stats` — счётчики по статусам через `io.count`.
- `GET /v1/dead` — содержимое dead-letter очереди `deliveries`: id и ошибка.

Статусы: `pending` → `retrying` (попытка не удалась, будет повтор) →
`delivered` либо `dead` (бюджет повторов исчерпан, сообщение уходит в DLQ).

## Модель

`Event` — одно принятое событие: `id`, `source`, `key`, `eventType`,
`payload`, `status`, `attempts`, `failFirst`, `receivedAt`, `deliveredAt`.
Ключ идемпотентности хранится отдельной записью `k:<source>:<key> → eventId`
в том же kv.

`job deliver(eventId)` — консьюмер очереди `deliveries`, `retry: 2` (три попытки — ровно бюджет `MAX_ATTEMPTS` тела).
Тело увеличивает `attempts`, пишет статус и, если `attempts <= failFirst`,
возвращает `{ error: 'Transient' }` — runtime сам повторяет сообщение, а после
бюджета кладёт его в DLQ. Повторная доставка идемпотентна на уровне факта:
одно событие — одна запись, меняются только `attempts`/`status`.

## Запуск

```bash
arcod check
arcod build --impl
arcod run --impl --port 8092   # http://localhost:8092/healthz
./smoke.sh                     # полный прогон с проверками
```

Остановка: `arcod run --down --impl`.

`store` и `events` привязаны к разным redis-хостам (`kv` и `queue`):
если указать один хост, генератор compose выдаёт дубликат сервиса — issue #5.

## Пример

```bash
curl -sS -X POST localhost:8092/v1/hooks/github \
  -H 'content-type: application/json' \
  -d '{"key":"evt-42","eventType":"push","payload":"{\"ref\":\"main\"}"}'
# {"event":{...,"status":"pending","attempts":0},"duplicate":false}

sleep 1
curl -sS localhost:8092/v1/events/<id> | jq '{status,attempts}'
# {"status":"delivered","attempts":1}

# повтор того же ключа
curl -sS -X POST localhost:8092/v1/hooks/github \
  -H 'content-type: application/json' \
  -d '{"key":"evt-42","eventType":"push","payload":"{}"}' | jq .duplicate
# true
```

## Опыт использования Arc

- **Очередь и job читаются хорошо.** `job` с `on:`/`retry:` и
  `io.queuePublish` — компактно; весь lifecycle (ack/nack, requeue, DLQ)
  реально живёт в runtime, тело остаётся функцией сообщения.
- **Идемпотентность — составной `unique`.** `rules { unique Event.(source, key) }`
  — это атомарный арбитр: `insert` при гонке бросает `Conflict`, и тело
  отвечает существующим событием с `duplicate: true`. Ручной ключ `k:<source>:<key>`
  из kv убран, `io.load/save` больше не нужны.
- **Счётчики — `io.count`.** `stats` делает пять count-запросов вместо
  вычитки страницы `io.find`; `GET /v1/dead` читает `io.queueDead('deliveries')`.
- **Один Redis на три capability** больше не дублирует сервис в compose
  (issue #5), а `io.fetch(...)` в теле разрешён sandbox'ом (#6) — обход
  `io.find` и эндпоинт DLQ больше не нужны.
- **Job с одним параметром** получает значение, а не объект (#8): публикация
  `io.queuePublish('deliveries', id)` доходит до `input.eventId` как строка.
- `W012` остаётся для операций без `examples`: литералы списков теперь
  доступны (#3), но примеры для очереди с внешним потребителем пока не писали.

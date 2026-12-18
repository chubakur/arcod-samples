# 012 — Field dispatch (диспетчер выездов)

Система сервисной компании: заявки на выезд мастера, подбор техника по городу
и навыку, фотоотчёт в S3, уведомление клиента письмом через mailpit. Заявка
создаётся по HTTP и сразу получает ответ; назначение техника и уведомление —
фоновые консьюмеры очереди.

## Схема

```
             POST /v1/tickets                    ┌──────────────┐
 клиент ───────────────────────────► FieldDispatch ─── insert ──► PostgreSQL (ticket, tech)
             GET  /v1/tickets/:id         │      │
             POST .../complete            │      ├── blobPut ───► S3 (ticket/<id>/*)
                                          │      │
                                          │      └── publish ───► Redis queue
                                          │                          │
                                          │        ┌─────────────────┘
                                          │        ▼
                                          │   dispatch (job) ──► Router.offer  (HTTP)
                                          │        │                 │
                                          │        └── update ticket ◄┘
                                          │
                                          └── notify (job) ───► mailpit (mail)

 Router — внешний сервис маршрутизации. В dev его изображает
 mock/router.mjs на :9098, в проде — чужой сервис, адрес из ROUTER_URL.
```

## Компонент → provider

| Компонент | Возможность | Provider (dev) | Что делает |
|-----------|-------------|----------------|------------|
| Заявки, техники | `sql` | PostgreSQL 16 | таблицы `ticket`, `tech`, миграции из модели |
| Очередь задач | `queue` | Redis 7 | `dispatch`, `notify`; at-least-once, retry, dead letter |
| Фотоотчёты | `blob` | S3 (moto) | `ticket/<id>/<key>` |
| Маршрутизация | `endpoint` (external service) | mock HTTP :9098 | `POST /v1/offers` |
| Письма клиенту | `mail` | mailpit | `io.mailSend` в `notify` |
| ID | `ids` | local | uuid заявок и техников |

Внешние системы: PostgreSQL, Redis, S3, mailpit и Router; на каждый job — свой
фоновый консьюмер.

## API

| Метод и путь | Операция | Что делает |
|--------------|----------|------------|
| `POST /v1/tickets` | `open` | создаёт заявку, считает SLA по приоритету, публикует `dispatch` |
| `POST /v1/technicians` | `registerTech` | регистрирует техника с навыками |
| `GET /v1/tickets/:id` | `get` | заявка по id |
| `GET /v1/tickets?city=&status=` | `board` | очередь заявок, `order dueAt asc` |
| `GET /v1/stats?city=` | `stats` | `count` по queued/assigned/done |
| `POST /v1/tickets/:id/complete` | `complete` | пишет фото в S3, закрывает заявку, публикует `notify` |
| `GET /v1/tickets/:id/report` | `report` | читает фото из S3 |

Приоритет 1/2/3 → SLA 4/12/48 часов. Назначение идемпотентно: повторная
доставка сообщения не назначает второго техника (статус уже `assigned`).

## Запуск

```bash
arcod check
arcod build --impl --port 8097
arcod run --impl --port 8097      # postgres + redis + s3 + mailpit
./smoke.sh                        # сборка, запуск, HTTP-проверки, PASS
```

Остановка: `arcod run --down --impl` или
`docker compose -f .arcod/build/docker-compose.yml down -v`.

## Опыт использования Arc

- `io.count(entity, {where})` закрывает счётчики без сканирования — `stats`
  это три count-запроса, а не выборка всех заявок.
- `find` с `order`, `limit` и операторами (`eq/ne/in/gt/...`) хватило для
  доски заявок; keyset-курсор не понадобился, но он есть.
- Джобы получают параметр по имени (`input.ticketId`), публикация —
  `io.queuePublish('dispatch', id)`; связка «очередь + job» читается как
  один контракт, менять тело на транспорт не приходится.
- `external service` + `io.remote` хорошо изолируют чужой сервис: адрес
  приходит из окружения, в compose `localhost` переписывается на
  `host.docker.internal`, контейнер мока поднимать не нужно.
- Blob-ключи строятся в теле (`ticket/<id>/<key>`), модель их не знает —
  удобно, но нет декларации «сколько фото и какого размера»; ограничение
  живо только в коде.

## Что изменилось после закрытия старых issue

- **postgres снова основной стор (#29).** `bind store -> postgres`, smoke
  поднимает PostgreSQL 16; SCRAM-рукопожатие работает.
- **Навыки — настоящий `list<string>` (#31).** `Tech.skills` хранится
  массивом, `dispatch` ищет по `t.skills.includes(category)`; строка через
  запятую больше не нужна.
- **Уведомление — письмо (#33).** `notify` зовёт `io.mailSend` через
  capability `mail` (`bind mail -> mailpit`); внешний Router остался только
  для маршрутизации `offer`, его ответ читается как `{status, body}` (#32).
- **Расписание job доступно (#12).** `job` умеет `every`/`cron`; периодический
  обход SLA можно повесить на рантайм (в демо SLA считается при открытии).

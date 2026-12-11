# 089 — Билетная касса

Концертная касса продаёт места на зал: покупатель держит место пять минут,
касса списывает деньги через внешний платёжный шлюз, Python рисует билет в S3,
Node записывает заказ и шлёт письмо, а Go-турникет пропускает билет ровно один
раз и пишет вход в ClickHouse. Три рантайма, два фоновых консьюмера, семь
внешних систем.

## Схема

```
                    ┌──────────────────┐  ticket_issued   ┌──────────────────┐
 buyer ───────────► │ EventDesk (Node) │ ───────────────► │ TicketMill       │
 operator ────────► │ POST /v1/holds   │                  │ (Python)         │
                    │ POST /v1/orders  │ ◄─────────────── │ ticket_ready     │
                    └──────┬───────────┘                  └────────┬─────────┘
                           │ SQL + kv                              │ S3
                           ▼                                       ▼
                     PostgreSQL / Redis                       MinIO / S3
                           │
                           │ ticket_ready (consumer: mail + Ticket row)
                           ▼
                    ┌──────────────────┐   POST /scan    ┌──────────────────┐
 turnstile ───────► │ Turnstile (Go)   │ ──────────────► │ Redis claim      │
                    │ читает S3        │                 │ entry:<ticketId> │
                    └──────┬───────────┘                 └──────────────────┘
                           │ ClickHouse
                           ▼
                     Admission (OLAP)
```

* **EventDesk (Node)** — дверь и единственный писатель SQL: события, места,
  заказы, билеты. Он же держит место в Redis: `io.claim('hold:<event>:<seat>',
  300)` — атомарный SET NX, рядом запись `holdrec:...` с `holdId`, которую
  обязан предъявить checkout. Платёжный шлюз зовётся здесь же.
* **TicketMill (Python)** — консьюмер `ticket_issued`: рендерит текстовый билет,
  кладёт его в S3 по ключу, который зарезервировал Node, и публикует
  `ticket_ready`. Своей таблицы у него нет.
* **Turnstile (Go)** — турникет: `POST /v1/tickets/:ticketId/scan` сначала
  занимает `entry:<ticketId>` в Redis на 24 часа, потом читает объект из S3,
  проверяет строку `TICKET <id>`, пишет `Admission` в ClickHouse. Повторный
  скан — 409, а не второй вход.

## API

| Метод | Путь | Роль | Что делает |
|---|---|---|---|
| POST | `/v1/events` | operator | Открывает шоу и создаёт места A1..An одной транзакцией; повтор имени — 409 |
| GET | `/v1/events/:eventId` | — | Публичная карточка шоу |
| GET | `/v1/events/:eventId/seats` | — | Публичная карта мест: label и state |
| POST | `/v1/holds` | buyer | Держит место 300 секунд; второй покупатель получает 409 |
| POST | `/v1/orders` | buyer | Списывает деньги, пишет заказ, помечает место `sold`, публикует `ticket_issued`; отказ карты — 402 `PaymentDeclined`, hold остаётся |
| GET | `/v1/orders/:orderId` | buyer, operator | Заказ; `ticketKey` появляется после Python и Node-консьюмера |
| GET | `/v1/tickets/:ticketId/file` | buyer, operator | Билет из S3 как файл `text/plain` |
| POST | `/v1/tickets/:ticketId/scan` | public (Go) | Один вход на билет; повтор — 409 |
| GET | `/v1/board` | operator | SQL: события, места, продажи, деньги; ClickHouse: входы |
| GET | `/v1/ping` | — | Живость каждого из трёх сервисов |

## Компонент → provider

| Компонент | Рантайм | Capability | Provider |
|---|---|---|---|
| EventDesk | Node | `store: sql` | PostgreSQL 16 |
| EventDesk | Node | `events: queue` | Redis 7 |
| EventDesk | Node | `holds: kv(ttl: 300s)` | Redis 7 |
| EventDesk | Node | `files: blob` | MinIO / S3 |
| EventDesk | Node | `mail: mail` | Mailpit |
| EventDesk | Node | `auth: identity` | Keycloak (realm `arcod`) |
| EventDesk | Node | `analytics: olap` | ClickHouse 24.8 |
| EventDesk | Node | `uuid: ids` | local |
| EventDesk | Node | `PaymentGateway` | endpoint → мок на хосте, `:9094` |
| TicketMill | Python | `events: queue` | Redis 7 |
| TicketMill | Python | `files: blob` | MinIO / S3 |
| Turnstile | Go | `holds: kv` | Redis 7 |
| Turnstile | Go | `files: blob` | MinIO / S3 |
| Turnstile | Go | `analytics: olap` | ClickHouse 24.8 |

Внешние системы: **PostgreSQL, Redis, MinIO/S3, Keycloak, Mailpit,
ClickHouse, платёжный шлюз (мок)** — семь.

## Запуск

```bash
cd 089-ticketing
arcod check .
arcod build --impl
node mocks/payments.mjs 9094 &          # платёжный шлюз
arcod run --impl --port 8094            # 8095 Python, 8096 Go
./smoke.sh                              # всё сам: clean, build, run, проверки, PASS
```

Остановка:

```bash
arcod run --down --impl
# или
docker compose -f .arcod/build/docker-compose.yml down -v
```

Тесты Keycloak: `ops/ops` (operator), `buyer/buyer`, `buyer2/buyer2` (buyer).
Платёжный мок: токен `card-ok` одобряет, `declined` отвечает 402.

## Что проверяет smoke.sh

* анонимный `POST /v1/holds` — 401 без схемы;
* создание шоу, дубль имени — 409, `seatCount: 0` — 400;
* карта мест A1..A3, hold A1, второй покупатель — 409;
* две параллельные заявки на A3 дают ровно один 201 и один 409 (SET NX);
* checkout A1: 5000 центов, заказ `paid`, билет в S3, письмо;
* Go-турникет: первый скан 200, второй 409 `Conflict`;
* отказ карты на A2 — 402 `PaymentDeclined`, место остаётся `free`, повтор с
  `card-ok` по тому же hold проходит;
* борд: 1 событие, 3 места, 2 sold, 2 заказа, 2 билета, 2 входа, 10000 центов;
* покупателю `/v1/board` — 403; мок видел 2 одобрения, 1 отказ и 10000 центов.

Итог последнего прогона: `check` — 0 ошибок (12 W012: у операций нет
`examples`), `smoke.sh` — PASS.

## Опыт использования Arc

**Что понравилось.**

* Мультиязычный модуль собрался без правок: Node — дверь и SQL, Python —
  консьюмер и S3, Go — турникет, Redis и ClickHouse. `build --impl` сам
  разложил тела по `impl/EventDesk`, `impl/TicketMill`, `impl/Turnstile`.
* `io.claim` + `io.set` дали ровно ту семантику, которая нужна кассе: SET NX
  решает гонку двух покупателей, TTL 300s освобождает место, а запись с
  `holdId` не даёт чужому checkout воспользоваться чужим hold.
* `auth transactional op createEvent` действительно атомарен: шоу и все места
  коммитятся вместе, дубль имени ловится unique-правилом, а не ручной проверкой.
* Декларируемая ошибка со своим статусом (`error PaymentDeclined status 402`)
  доехала до HTTP как 402, а тело отказа шлюза не превратилось в 500.
* Go-кит прочитал объект, который записал Python, по одному и тому же ключу:
  `BLOB_PREFIX` пуст, `objects/` никто не добавляет.
* `io.aggregate('Order', { op: 'sum' })` и `olapSelect` с `count` позволили
  собрать борд без вычитки строк.

**Что пришлось обходить.**

* Go-сервис не может объявить `auth`/`roles` (A134/A133), поэтому турникет —
  `public op`, и единственный секрет — ключ объекта в QR. Это осознанно слабее
  ролевой проверки; см. #145.
* `arcod impl` пишет только Node-тела. Python и Go пришлось писать руками по
  README к китам; сигнатуры и маппинг `OpError` компилятор не подсказывает,
  только требует файл. См. #146.
* Платёжный вызов остался в Node, а не в Python-консьюмере, из-за известного
  холодного старта `io.remote` в Python-джобе (#143): пример не должен зависеть
  от этого пути.
* У `olapAppend` нет ключа идемпотентности (#118). Турникет занимает
  `entry:<ticketId>` до записи и отпускает claim, если append упал; это
  защищает от повторов, но не делает append ровно-один-раз при падении между
  успешной записью и подтверждением.
* `io.find` без `order` вернул места в произвольном порядке (A2, A1, A3).
  Для карты мест это нормально, но smoke пришлось писать по `label`, а не по
  индексу.

## Чего не хватило

| Пункт | Issue |
|---|---|
| Go-сервис не может нести `auth`/`roles`: турникет обязан быть публичным, роль оператора не проверить | [#145](https://github.com/chubakur/arcod/issues/145) (новый) |
| `arcod impl` генерирует только Node-тела; для Go/Python нет даже заглушек по контракту | [#146](https://github.com/chubakur/arcod/issues/146) (новый) |
| Python-джоб `io.remote` падает на холодном старте — платёжный вызов оставлен в Node | [#143](https://github.com/chubakur/arcod/issues/143) |
| `olapAppend` без ключа идемпотентности — вход держится на claim, а не на append | [#118](https://github.com/chubakur/arcod/issues/118) |

Статус: **done**. `check` — 0 ошибок, `smoke.sh` — PASS; три рантайма и семь
внешних систем работают.

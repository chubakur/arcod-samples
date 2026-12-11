# 088 — Контейнерный терминал

Контейнерный терминал принимает боксы по окнам приёма: водитель бронирует
окно у ворот, ворота закрывают окно и передают бокс крану, Go выбирает блок по
весу и фиксирует перемещение, Python читает запечатанный в S3 манифест,
считает пошлину и пишет квитанцию CSV, Node проводит счёт, шлёт письмо
грузополучателю и отвечает на пульт. Три рантайма, два фоновых консьюмера,
семь внешних систем.

## Схема

```
                 ┌──────────────┐   gate_in    ┌────────────────┐
 trucker ──────► │ Gate (Node)  │ ───────────► │ Yard (Go)      │
 operator ─────► │ POST /slots  │              │ claim крана    │
                 │ POST /arrive │ ◄─────────── │ yard_placed    │
                 └──────┬───────┘              └───────┬────────┘
                        │ SQL                          │ kv + olap
                        ▼                              ▼
                  PostgreSQL                    Redis / ClickHouse
                        │
                        │ customs_requested              customs_decided
                        ▼                                      │
                 ┌──────────────┐  S3 манифест   ┌────────────┴───────┐
                 │ Customs      │ ─────────────► │ манифест, пошлина, │
                 │ (Python)     │ ◄───────────── │ квитанция CSV      │
                 └──────────────┘                └────────────────────┘
                        ▲
                        │ POST /v1/screen (из Gate)
                 ┌──────┴───────┐
                 │ customs mock │  внешний шлюз, отдельный процесс
                 └──────────────┘
```

* **Gate (Node)** — дверь и единственный писатель SQL: контейнеры, окна,
  счета. Он же зовёт таможенный шлюз (у операции объявлен `Unavailable`) и
  отдаёт квитанцию файлом.
* **Yard (Go)** — консьюмер `gate_in`: берёт кран через `io.KV.Claim`,
  выбирает блок по весу, пишет строку `YardMove` в ClickHouse и отвечает
  `yard_placed`. `io.MessageID()` — id перемещения, поэтому повтор доставки
  не двигает кран дважды.
* **Customs (Python)** — консьюмер `customs_requested`: читает манифест из S3,
  проверяет `hsCode`, считает пошлину по ставке шлюза, пишет CSV-квитанцию в
  S3 и отвечает `customs_decided`.

## API

| Метод | Путь | Роль | Что делает |
|---|---|---|---|
| POST | `/v1/containers` | operator | Заводит бокс, манифест кладёт в S3 (`manifests/<code>.json`); повтор кода — 409 |
| POST | `/v1/slots` | trucker | Бронирует окно `(day, hour, gate)`, пара уникальна |
| POST | `/v1/slots/:slotId/arrive` | trucker | Закрывает окно, публикует `gate_in`; повтор — 409 |
| POST | `/v1/containers/:containerId/declare` | operator | Спрашивает таможенный шлюз, публикует `customs_requested` |
| GET | `/v1/containers/:containerId` | operator, trucker | Состояние, блок, кран, таможня, счёт |
| GET | `/v1/invoices/:invoiceId` | operator, trucker | Пошлина, обработка, итог, reference |
| GET | `/v1/invoices/:invoiceId/file` | operator, trucker | CSV-квитанция (`file: "text/csv"`) |
| GET | `/v1/board` | operator | SQL-счётчики + перемещения из ClickHouse + сумма счетов |
| GET | `/v1/ping` | — | Живость каждого из трёх сервисов |

## Компонент → provider

| Компонент | Рантайм | Capability | Provider |
|---|---|---|---|
| Gate | Node | `store: sql` | PostgreSQL 16 |
| Gate | Node | `events: queue` | Redis 7 |
| Gate | Node | `files: blob` | MinIO / S3 |
| Gate | Node | `mail: mail` | Mailpit |
| Gate | Node | `auth: identity` | Keycloak (realm `arcod`) |
| Gate | Node | `analytics: olap` | ClickHouse 24.8 |
| Gate | Node | `uuid: ids` | local |
| Gate | Node | `CustomsGateway` | endpoint → мок на хосте, `:9093` |
| Yard | Go | `events: queue` | Redis 7 |
| Yard | Go | `cache: kv` | Redis 7 |
| Yard | Go | `analytics: olap` | ClickHouse 24.8 |
| Customs | Python | `events: queue` | Redis 7 |
| Customs | Python | `files: blob` | MinIO / S3 |

Внешние системы: **PostgreSQL, Redis, MinIO/S3, Keycloak, Mailpit,
ClickHouse, таможенный шлюз (мок)** — семь.

## Запуск

```bash
cd 088-container-terminal
node mocks/customs.mjs 9093 &        # внешний таможенный шлюз

arcod check .
arcod build --impl
arcod run --impl --port 8091         # 8091 Gate, 8092 Yard, 8093 Customs
```

Проверка целиком (сборка, запуск, все HTTP-проверки):

```bash
./smoke.sh                            # ARCOD_JS=/path/to/bin/arcod.mjs для checkout'а
```

Остановка: `arcod run --down --impl` или
`docker compose -f .arcod/build/docker-compose.yml down -v`.

`smoke.sh` проходит сценарий: аноним — 401, регистрация 40-футового бокса,
повтор кода — 409, кривой размер — 400, бронь окна и повтор окна — 409,
приезд машины, Go кладёт 26 т в блок B и берёт `crane-B-1`, объявление,
Python пишет квитанцию, Node проводит счёт `22500 + 18000 = 40500` и шлёт
письмо, затем второй бокс с кодом `TGHU…` шлюз не пропускает — `hold` без
счёта и без письма, пульт показывает `containers 2, inYard 2, cleared 1,
moves 2, billedCents 40500`, водителю на пульт — 403.

## Опыт использования Arc

Что сработало без обходов:

* три рантайма в одном модуле (`language: go`, `language: python`), Go и
  Python — полноценные консьюмеры очереди;
* `auth op` + `roles:` на операции: аноним получает 401 до валидации тела,
  водитель не видит пульт (403), оператор не бронирует окно от лица водителя;
* `unique Slot.(day, hour, gate)` — составной ключ, повтор окна даёт 409;
* `file: "text/csv", "invoice.csv"` отдаёт байты S3 с media-типом, а не JSON;
* `io.blobPut/Get` и `io.QueuePublish` из Python, `io.OlapAppend` из Go,
  `io.olapSelect` из Node — один ClickHouse, одна таблица `YardMove`;
* `io.KV.Claim` в Go — кран не выдаётся дважды, `io.MessageID()` делает
  перемещение идемпотентным;
* W057 на `check`: публикация лишнего поля в топик джоба теперь называется
  до запуска, а консьюмер пишет ту же строку в лог на всех трёх рантаймах;
* `io.find` отвечает `{items, next}` — пульт сначала складывал это в массив
  и получал 500; в README это описано, ошибка была в теле.

Чего не хватило и как обошли:

* **#143** — Python-джоб не смог вызвать внешний сервис на холодном старте
  (`Errno 101`, один раз `Errno -2`), хотя тот же вызов из `exec` в том же
  контейнере и `io.remote` из Node отвечали 200. Вызов шлюза перенесён в
  операцию двери (`declareCustoms`), Python остался на манифесте, пошлине и
  CSV.
* **#144** — в сгенерированный compose нельзя добавить свой контейнер: мок
  таможни живёт отдельным процессом на хосте, поэтому все вызовы идут через
  `localhost` → `host.docker.internal`. Попытка поднять мок контейнером в
  сети проекта упёрлась в #143.

## Чего не хватило

| Пункт | Issue |
|---|---|
| Python-джоб: `io.remote` на холодном старте даёт `Errno 101`/`Errno -2`, тогда как Node и интерактивный процесс в том же контейнере получают 200 | [#143](https://github.com/chubakur/arcod/issues/143) (новый) |
| Compose: нельзя объявить дополнительный контейнер (мок внешней системы), сгенерированный compose перезаписывается | [#144](https://github.com/chubakur/arcod/issues/144) (новый) |

## Контроль фидбека

| Пункт README «Чего не хватило» | Issue |
|---|---|
| Python-джоб `io.remote` на холодном старте | #143 (новый) |
| Нет способа добавить контейнер мока в compose | #144 (новый) |

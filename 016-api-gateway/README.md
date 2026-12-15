# 016 — API-gateway: ключи, квоты, прокси и журнал доступа

Шлюз перед внешним API: оператор выпускает API-ключ с лимитом запросов в
минуту, клиент ходит через wildcard-маршрут `ANY /gateway/*`, шлюз проверяет
ключ в Redis, считает квоту, проксирует метод/путь/запрос/`payload` во внешний
upstream и отвечает его же статусом и телом. Каждый успешный вызов публикует
событие в очередь, а фоновый консьюмер пишет строку в журнал ClickHouse.

## Компоненты → провайдеры

| Компонент | Роль | Провайдеры |
|---|---|---|
| Gateway (Node, http) | `ANY /gateway/*`, выпуск/отзыв ключей, проверка квоты, прокси | `identity` (Keycloak), `kv` (Redis: ключи и `counter`), `queue` (Redis), `endpoint` (upstream), `ids` |
| LogWriter (Node, http) | консьюмер `events.access`, запись строк в журнал, чтение журнала | `queue` (Redis), `olap` (ClickHouse), `identity` (Keycloak) |
| Upstream | внешняя система за шлюзом; для smoke — мок в `compose.override.yml` | `endpoint(url: http://upstream:9099)` |
| Keycloak | токены операторов для `auth op` | `identity` |
| Redis ×2 | `kv` (ключи/квоты) и `queue` (события доступа) | `kv`, `queue` |
| ClickHouse | таблица `AccessLog` (`olap`) | `olap` |

Пять провайдеров (`identity`, `kv`, `queue`, `olap`, `endpoint`) и фоновая
работа: очередь + консьюмер.

## API

| Метод и путь | Кто | Что делает |
|---|---|---|
| `GET /v1/ping` | все | healthz шлюза |
| `POST /v1/keys` | оператор (Bearer) | выпустить ключ: `tenant`, `quotaPerMinute` → 201 `{ key, ... }` |
| `DELETE /v1/keys/:key` | оператор (Bearer) | отозвать ключ (`active: false`) |
| `ANY /gateway/*` | клиент с `X-Api-Key` | прокси на upstream; `relay: status` отдаёт статус и тело upstream |
| `GET /v1/access?tenant=&limit=` | оператор (Bearer) | последние строки `AccessLog` из ClickHouse (LogWriter) |
| `GET /v1/ping` (LogWriter) | все | healthz консьюмера (порт рядом) |

## Запуск

```bash
arcod check                      # 0 ошибок
arcod test --impl                # examples Gateway: 3/3
arcod build --impl
arcod run --impl --port 8100
./smoke.sh                       # build, compose up, Keycloak, прокси, PASS
```

`smoke.sh` проверяет: публичный ping, 401 без токена на выпуске ключа, выпуск
ключа оператором `ops`, два успешных прокси-вызова (GET с query и POST с
`payload`) с ответом и заголовком `x-tenant` от мока upstream, 429 на третьем
вызове по квоте 2/мин, появление двух строк в `GET /v1/access`, 401 после
`DELETE /v1/keys/:key`.

Остановка: `docker compose -f .arcod/build/docker-compose.yml -f compose.override.yml down -v`.

## Что умеет и чего не умеет

* `request()` даёт `method`, `path`, `suffix`, `query`, `headers`; тело
  `request()` не отдаёт, поэтому прокси передаёт upstream только поле
  `payload` из параметров операции (для JSON-клиентов `{"payload":"..."}`).
  Произвольное сырое тело без объявленного параметра пока не пробросить —
  это ограничение языка, не шлюза.
* Query собирается из `request().query` вручную (body) и дописывается к
  `suffix`; без этого upstream не видел бы `?q=`.
* Wildcard-маршрут и `relay: status` есть только у Node-кита (A129), поэтому
  шлюз — Node; консьюмер тоже Node.
* `auth op` требует Bearer-токен Keycloak, но в примере не ограничен ролью
  `admin`: в `realm.json` роль есть у `ops`, однако example-runner без актёра
  должен уметь прогнать `createKey` в `arcod test`. В боевом сервисе добавьте
  `roles: admin` на операции оператора.
* Журнал доступа асинхронный: строка появляется в ClickHouse после консьюмера
  (smoke ждёт до 10 с). Повтор сообщения защищён `idempotencyKey` = id события.

## Опыт использования Arc

**Что хорошо.** Wildcard-маршрут с `request().suffix` и `relay: status` —
ровно то, что нужно шлюзу: не нужно объявлять каждый путь клиента, а статус и
тело upstream доходят до клиента без переупаковки. `io.counter(key, 1, 120)`
даёт минутное окно квоты без отдельного планировщика, `io.queuePublish` +
`job` на `events.<topic>` — минимальный консьюмер, а `olapAppend` с
`idempotencyKey` делает ретраи журнала безопасными.

**Что пришлось обойти.** `request()` не содержит сырого тела запроса — для
прокси пришлось принимать `payload` параметром операции. `io.olapSelect` в
тестовом раннере требует живого ClickHouse, поэтому `arcod test` гоняет только
шлюз (у LogWriter нет examples), а чтение журнала проверяется в smoke.

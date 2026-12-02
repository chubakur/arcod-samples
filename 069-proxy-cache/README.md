# 069 — Proxy cache

Небольшой кэш перед одним внешним API: котировки читаются из Redis, свежие
отдаются сразу, устаревшие — сразу и с фоновым обновлением, холодные — после
запроса к upstream. Задержанное обновление ставится в очередь через
`publishLater`, а каждое обращение пишется строкой в ClickHouse.

Это не универсальный HTTP-прокси: операция пока не видит входящий путь и
заголовки (chubakur/arcod#99), поэтому поверхность upstream — три объявленных
маршрута. Идея 016 (API-gateway) ждёт #99; здесь показано, что можно сделать
сегодня.

## Компоненты

| Компонент | Роль | Provider |
|-----------|------|----------|
| Gateway (Node) | HTTP, политика кэша, вызов upstream, job обновления | redis (kv + queue), clickhouse (olap), endpoint, ids |
| Redis | записи кэша `quote:<symbol>`, очередь `quote_refresh` | `kv`, `queue` |
| ClickHouse | строки `CacheEvent`: hit/miss/stale/refresh/error | `olap` |
| Upstream API | мок на хосте :8096, цена растёт с каждым вызовом | `endpoint` |

Внешних систем три: Redis, ClickHouse и upstream. Рантайм один — Node;
многорязычные сценарии живут в 054–068, здесь проверяется именно политика
кэша и `publishLater`.

## Политика

- `FRESH = 3s`: запись отдаётся как `hit`.
- `STALE = 30s`: запись отдаётся как `stale`, и в очередь уходит
  `quote_refresh`; job обновляет её в фоне.
- старше `FRESH + STALE`: запись не используется, запрос идёт в upstream
  (`miss`).
- `POST /v1/prefetch/:symbol?afterSeconds=N` кладёт `quote_refresh` в очередь
  с задержкой N секунд — без таймера в сервисе.

TTL самой записи в Redis — час; логическое устаревание считается по
`fetchedAt` внутри JSON, поэтому «свежая», «устаревшая» и «мёртвая» — это три
состояния одной записи, а не три разных ключа.

## API

| Метод | Путь | Что делает |
|-------|------|------------|
| GET | `/v1/quotes/:symbol` | hit / stale (+ refresh) / miss |
| POST | `/v1/prefetch/:symbol` | `publishLater` обновления, 202 |
| GET | `/v1/stats` | счётчики по `outcome` из ClickHouse |
| GET | `/v1/ping` | проба |

Ошибки: пустой символ — `400 Invalid`; upstream не ответил 200 — `503
Unavailable` (в модели объявлена ошибка, не 500).

## Запуск

```bash
arcod check                 # 0 ошибок, W012 на пробы
arcod build --impl --port 8097
./smoke.sh                  # mock upstream + compose + сценарий, PASS
```

Остановка: `arcod run --down --impl` или
`docker compose -f .arcod/build/docker-compose.yml down -v`.

## Сценарий smoke

1. `check` без ошибок; `build --impl` собирает сервис.
2. Мок upstream на :8096 отвечает `/quote/:symbol`, цена растёт с каждым
   вызовом.
3. Первый `GET /v1/quotes/AAPL` — `miss`, цена N.
4. Второй — `hit`, цена та же.
5. Пауза 4 секунды, третий — `stale`, цена та же, в очереди появляется
   refresh.
6. Пауза 2 секунды, четвёртый — `hit`, цена уже больше N: job обновил запись.
7. `POST /v1/prefetch/MSFT` с `afterSeconds: 2` → 202; через 3 секунды
   `GET /v1/quotes/MSFT` — `hit`, запись создал отложенный job.
8. `GET /v1/stats` — `miss`, `hit`, `stale` и `refresh` больше нуля.

## Опыт использования Arc

**Что получилось хорошо.**

- `kv(ttl: 3600s)` + `fetchedAt` внутри записи даёт stale-while-revalidate
  без второго ключа и без фонового таймера: `hit`, `stale` и `miss` — это
  ветки одного тела.
- `publishLater(topic, message, delaySeconds)` — ровно то, чего не хватало
  dunning- и auction-примерам: отложенная работа живёт в очереди, а не в
  `POST /admin/tick`.
- `olap.append`/`olap.select` с `groupBy` и `count` дают статистику без
  SQL-проекции; ClickHouse-таблица создаётся из типа `CacheEvent`.
- `endpoint` — allow-list: тело называет путь, хост приходит из bind.
  Non-2xx от upstream — значение `{status, body}`, а не исключение, поэтому
  `Unavailable` объявляется явно.
- Ошибка job'а (upstream 5xx) — это retry, а старая запись всё это время
  читается: деградация видна в `cache: "stale"`, а не в 500.

**Чего не хватило.**

- **#99** — нет входящих заголовков/пути/query в теле операции. Поэтому это
  кэш перед тремя фиксированными маршрутами, а не прокси: API-gateway (016)
  без #99 не собрать.
- **#10** — нет `setIfAbsent`/лока на пару «symbol»: два одновременных stale
  запроса опубликуют два refresh. Для демо это безвредно (job идемпотентен по
  записи), для нагрузки нужен lock или дедуп по `messageId`.
- **W012** — у четырёх операций нет `examples`; smoke их заменяет.

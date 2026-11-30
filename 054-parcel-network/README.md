# 054 — Сеть посылок: сканы, live-состояние, этикетки и письма

Логистический хаб: посылка создаётся идемпотентно, сканы двигают счётчик и
уходят в очередь, фоновый консьюмер пишет последнюю позицию в kv, доставка
отправляет письмо, а статистика считается одним агрегатом. В работе **четыре
внешние системы** (PostgreSQL, Redis как очередь и kv, S3, Mailpit) и **два
фоновых консьюмера**; HTTP-ответ не ждёт ни скана, ни письма.

Это не «сервис + kv»: состояние — SQL, live-позиция — TTL-запись в Redis,
этикетка — байты в S3, уведомление — настоящее письмо через SMTP, а очередь
связывает HTTP и консьюмеры.

## Поток

1. `POST /v1/parcels` с `clientRef` создаёт строку и кладёт этикетку
   (`labels/<id>.txt`) в S3. Первый вызов — **201**, повтор с тем же
   `clientRef` — **200** и та же строка: идемпотентность объявлена как
   `status: created 201, existed 200`.
2. `POST /v1/parcels/:id/scans` вставляет скан, двигает `scans` через
   `io.updateWhere(..., { scans: { inc: 1 } })` и публикует событие `scan`.
   Повтор с тем же `clientScanId` — **200**, тот же скан и счётчик не растёт.
3. Консьюмер `relayScan` читает `scan` и пишет
   `parcel:<id>:live = { zone, status, at }` в kv-алиас (TTL 24 часа).
4. `GET /v1/parcels/:id` отдаёт строку из SQL и `live` из kv; если консьюмер
   ещё не отработал, `live: null`, а не выдуманное значение.
5. `GET /v1/parcels/:id/label` — настоящая выгрузка: байты из S3 с
   `content-type: text/plain` и
   `content-disposition: attachment; filename="label.txt"`.
6. Скан со `status: delivered` двигает посылку в `delivered`, ставит
   `deliveredAt` и публикует `delivered`; консьюмер `notify` отправляет
   письмо и ставит `notifiedAt`.
7. `GET /v1/stats` — два `io.count` и один `io.aggregate` (сумма COD), плюс
   длина dead-letter очереди через `io.dead('scan')`.

## Компонент → provider

| Компонент | Capability | Provider | Как объявлен |
|-----------|------------|----------|--------------|
| Посылки, сканы | `store: sql` | postgres | `bind store -> postgres(host: "db", port: 5432)` |
| Live-позиция (TTL 24 ч) | `live: kv` | redis | `bind live -> redis(host: "kv", port: 6379)` |
| Очередь `scan` / `delivered` | `events: queue` | redis | `bind events -> redis(host: "kv", port: 6379)` |
| Этикетка | `files: blob` | s3 | `bind files -> s3(host: "s3", port: 9000)` |
| Письмо о доставке | `mail` | mailpit | `bind mail -> mailpit` |
| Идентификаторы | `ids` | local | `bind uuid -> local` |

Postgres, Redis, MinIO и Mailpit поднимаются в `docker-compose.yml`; сервис
ждёт их healthcheck. Redis один на очередь и kv: провайдер дедуплицируется по
хосту, но у очереди и kv разные переменные (`QUEUE_REDIS_URL` и `KV_HOST`).

## API

| Метод и путь | Что делает |
|--------------|-----------|
| `POST /v1/parcels` | создаёт посылку; 201 или 200 на повтор `clientRef` |
| `POST /v1/parcels/:id/scans` | скан + счётчик + событие; 201 или 200 на повтор |
| `GET /v1/parcels/:id` | строка из SQL + live-позиция из kv |
| `GET /v1/parcels/:id/label` | байты этикетки из S3 как файл |
| `POST /v1/parcels/:id/deliver` | доставка вручную; 200, повтор — 409 |
| `GET /v1/stats` | счётчики, сумма COD, размер dead-letter |
| `GET /v1/dead` | содержимое dead-letter очереди `scan` |
| `POST /v1/admin/replay/:id` | повторная публикация `scan` (проверка идемпотентности) |

## Запуск

```bash
arcod check
arcod build --impl --port 8096
docker compose -f .arcod/build/docker-compose.yml up -d --wait
./smoke.sh
```

`smoke.sh` сам снимает старый compose, собирает проект, поднимает четыре
системы и проверяет: 201 → 200 на повторе, байтовую этикетку с заголовками,
счётчик сканов, live-позицию из kv, письмо в Mailpit, агрегат `1/1/1500`,
пустой dead-letter, повторную публикацию без новой строки, 409/400/404.
В конце печатает `PASS`.

## Опыт использования Arc

- **Идемпотентность наконец выражается статусом.** `status: created 201,
  existed 200` + `{ result, status: 'existed' }` — ровно то, чего не хватало
  в 042/050; повтор POST больше не врёт про создание.
- **kv-алиас рядом с SQL работает.** `uses store: sql` + `uses live: kv`
  с `bind live -> redis` больше не A094: `io.get/set` идут в Redis, а
  `arcod_kv` в Postgres остаётся пустым. Это закрывает #63 и #52.
- **Файл — это байты и заголовки.** `io.blobPutBytes/blobGetBytes` и
  `file: "text/plain", "label.txt"` дают настоящий download с
  `content-disposition`; обход с JSON-обёрткой из #53 больше не нужен.
- **`io.updateWhere` с `{ inc: 1 }`** — счётчик сканов не теряет шаг и не
  требует read-modify-write (закрывает практическую часть #58).
- **`io.dead` — имя, которое объявлено capability.** `io.queueDead` остался
  alias'ом; `GET /v1/dead` отвечает 200 (закрывает #61).
- **Консьюмер без результата.** У `relayScan` нет возвращаемого типа; тело
  всё равно возвращает объект, но bare-job с `return;` теперь подтверждается,
  а не уходит в dead-letter (закрывает #59).
- **Почта снова есть.** `mail` + `mailpit` + `io.mailSend` отправили
  настоящее письмо; это первый пример после возврата провайдера.
- **Мультиязычность упирается в ложный A106.** Отдельные сервисы на Python
  (`examples/tasks-sql-py`) и Go (`test/fixtures/go-project1`) собираются, но
  один модуль с node + python + go не проходит `arcod check`: A106 называет
  вложенное `impl/Hub/create.mjs` плоским `impl/create.mjs`, хотя тело лежит
  в папке сервиса. `build --impl` при этом собирает все три контекста.
  Спека и тела сохранены в [`attempt-multilingual/`](attempt-multilingual/),
  issue: [#69](https://github.com/chubakur/arcod/issues/69). Поэтому пример
  сдан как node-система, а мультиязычный вариант — `partial` до фикса.

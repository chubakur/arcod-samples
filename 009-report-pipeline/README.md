# 009 — Report Pipeline

Конвейер текстовых отчётов: загрузка в объектное хранилище, постановка задания
в очередь, обработка воркером и запись результата в реляционную БД. Четыре
интеграции в одном сервисе — не «сервис + kv».

## Стек

| Компонент | Роль | Provider |
|-----------|------|----------|
| `ReportPipeline` | HTTP API + consumer очереди | — |
| `db` | отчёты и outbox | `postgres` |
| `s3` | тело отчёта | `s3` (S3) |
| `queue` | очередь заданий | `redis` |

```
POST /v1/reports ──▶ postgres: status=queued
                 └─▶ s3: body
                 └─▶ outbox ──▶ redis jobs ──▶ consumer:
                                                    s3.read → count → postgres: done
```

Публикация идёт через outbox в той же транзакции, что и запись отчёта, поэтому
задание не теряется между коммитом и брокером.

## API

- `POST /v1/reports` — `{name, body}`; сохраняет тело, ставит в очередь, отдаёт запись.
- `GET /v1/reports/:id` — статус и статистика (`queued`, `done`, `failed`).
- `GET /v1/reports?status=&limit=` — список отчётов с keyset-курсором `next`.
- `POST /v1/reports/:id/retry` — вернуть в очередь; на `queued` — `409 Conflict`.

## Запуск

```bash
arcod check
arcod build --impl --port 8094
docker compose -f .arcod/build/docker-compose.yml up -d
./smoke.sh          # полный прогон, PASS в конце
```

Остановка: `docker compose -f .arcod/build/docker-compose.yml down -v`.
`arcod run --down` не используем — issue #2.

## Локальный нюанс

В этом окружении Docker не может скачать `motoserver/moto:latest` (pull access denied),
поэтому для локального прогона образ тегируется из уже имеющегося:

```bash
docker tag leto-local-s3:latest motoserver/moto:latest
```

На машине с обычным доступом к Docker Hub шаг не нужен.

## Опыт использования Arc

Проект переписан после исправлений #22/#23/#24: снова работает `bind store ->
postgres`, `io.fetch` вызывается напрямую, а `GET /v1/reports` восстановлен —
`io.find` со статусом, сортировкой `createdAt desc` и keyset-курсором `next`.
Песочница больше не путает `io.fetch` с сетевым вызовом, поэтому обход
`io['fetch']` убран.

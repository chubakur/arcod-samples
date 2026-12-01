# 063 — tenant-control

Мультитенантный control plane SaaS: воркспейсы, приглашения, роли, квоты и
аудит. Один вход через Keycloak, данные в Postgres, счётчики в Redis, экспорт
членов в S3, письма в Mailpit. Три рантайма: Node (edge), Go (метр), Python
(аудитор).

## Что за система

```
                 Keycloak (логин, роли)
                          |
  клиент --HTTP--> Api (Node) --SQL--> Postgres (tenants, members,
                     |  |  |                   invites, usage_events)
                     |  |  +--S3--> MinIO (CSV экспорт)
                     |  +-----SMTP--> Mailpit (приглашение, квота)
                     |
                     +--queue: usage--> Meter (Go) --INCRBY--> Redis counters
                     |                     |
                     |                     +--queue: quota--> Api: quotaWarning (Node)
                     +--queue: audit--> Audit (Python) --INCR--> Redis counters
                                            ^
                     Api --HTTP /v1/audit/:id--+
```

* **Api (Node)** — владелец строк и писем. Проверяет владельца тенанта на
  каждом чтении (изоляция — это запрос по `ownerId` из токена, а не фильтр
  после выборки), считает места, пишет CSV в S3 и отдаёт его байтами.
* **Meter (Go)** — единственный писатель счётчиков: одно событие — один
  `INCRBY`. Лимит приходит в сообщении, поэтому решение о квоте не зависит от
  второго чтения. Превышение публикует `quota` один раз на метрику и период.
* **Audit (Python)** — счётчики действий (invite/accepted/usage) по ключу
  `audit:<tenant>:<action>`; админский тотал — один HTTP-вызов.

## API

| Метод | Путь | Операция | Что делает |
|-------|------|----------|------------|
| POST | `/v1/tenants` | `createTenant` | воркспейс, уникальный slug, лимиты плана в kv |
| GET | `/v1/tenants` | `myTenants` | только свои воркспейсы |
| GET | `/v1/tenants/:tenantId` | `tenant` | чужой — 403, неизвестный — 404 |
| POST | `/v1/tenants/:tenantId/invites` | `invite` | место + письмо + аудит |
| POST | `/v1/invites/:token/accept` | `acceptInvite` | токен → member, повтор 409 |
| POST | `/v1/tenants/:tenantId/usage` | `recordUsage` | событие + публикация `usage` |
| GET | `/v1/tenants/:tenantId/usage` | `tenantUsage` | счётчики Go + места из SQL |
| POST | `/v1/tenants/:tenantId/export` | `exportMembers` | CSV в S3 и в ответе (`text/csv`) |
| GET | `/v1/tenants/:tenantId/audit` | `tenantAudit` | тоталы Python, роль `admin` |

## Компонент → provider

| Компонент | Provider | Зачем |
|-----------|----------|-------|
| `store: sql` | postgres | тенанты, участники, приглашения, события |
| `events: queue` | redis | темы `usage`, `quota`, `audit` |
| `quota: kv`, `counters: kv` | redis | лимиты и счётчики |
| `files: blob` | s3 (MinIO) | CSV-экспорт участников |
| `mail: mail` | mailpit | приглашение и предупреждение о квоте |
| `auth: identity` | keycloak | логин, `actor`, роль `admin` |
| `AuditApi`, `MeterApi` | endpoint (внутри compose) | межународный HTTP между рантаймами |

Итого шесть внешних систем: Postgres, Redis, S3, Mailpit, Keycloak и два
внутренних HTTP-сервиса (Meter, Audit) — минимум два провайдера и фоновые
консьюмеры выполнены с запасом.

## Запуск

```bash
arcod check                 # 0 ошибок, W012 на операциях без examples
arcod build --impl --port 8130
docker compose -f .arcod/build/docker-compose.yml up -d
# токен: docker compose exec service node -e "..." (см. smoke.sh)
./smoke.sh                  # сборка + запуск + HTTP-проверки, в конце PASS
arcod run --down --impl     # остановка
```

Smoke: health, тенант, дубликат slug 409, изоляция (чужой 403, неизвестный
404), приглашение с письмом в Mailpit, accept + повтор 409, лимит мест,
счётчик Go (100001), письмо о квоте, аудит Python под `ops`, экспорт
`text/csv` из S3.

## Опыт использования Arc

Что сработало без обходов:

* `unique Tenant.slug` и `unique Invite.token` — дубликат приходит как
  объявленный `Conflict` (409), без ручной проверки в теле.
* `roles: admin` на операции — владелец без роли получает 403, а `ops` из
  realm — 200; `auth.actor` даёт стабильный `ownerId` для изоляции.
* `file: "text/csv", "members.csv"` — ответ байтами с `content-type: text/csv`
  и именем файла; тот же буфер уже лежит в S3.
* Один Go-консьюмер (`events.usage`) и один Python-консьюмер (`events.audit`)
  собираются и работают без Node; Go публикует `quota`, Node её читает.
* `on error` для 403/404/409 и `post:` на результат — `check` проходит с
  0 ошибок, включая go/python сервисы в одном модуле.

Чего не хватило (и как обошли):

1. **kv-алиас не межъязыковой.** Node `io.get/io.set` пишет конверт
   `{"b":…,"h":…}` под ключом `msg:<key>`, а Go-кит читает/пишет сырой
   `<key>` (INCRBY). Один Redis, но два пространства имён: счётчик Go не
   виден Node через `io.get`, а лимит, записанный Node, не виден Go.
   Обошли: лимит едет в сообщении очереди, счётчики Node читает через HTTP-оп
   Go (`MeterApi.usageOf`). Issue: #87.
2. **Go-консьюмер мапит payload только на объявленные параметры.** Поля,
   которых нет в сигнатуре `job`, молча отбрасываются — лимит и период
   пришлось объявить параметрами job'а. Поведение описано в README Arcod, но
   ошибка не диагностируется: тело видит `0`/`""`. Стоит хотя бы debug-строка.
3. **Один язык — один набор эффектов.** Python и Go не умеют `mail`/S3/роли,
   поэтому письма и экспорт остались в Node; это осознанное ограничение китов,
   не блокер.

## Известные ограничения примера

* Роль в приглашении не назначается в Keycloak — роли тенанта живут в
  Postgres; для демо хватает `roles: admin` на аудите.
* Счётчик квоты не пересчитывается из SQL: источник истины — Redis, а
  `usage_events` — журнал. Пересборка счётчиков — отдельная задача.
* Письмо о квоте уходит один раз на метрику и период (маркер без TTL).

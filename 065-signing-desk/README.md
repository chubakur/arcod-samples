# 065 — Signing desk

Система электронного подписания документов: владелец собирает конверт из
документа в S3 и упорядоченного списка подписантов, каждый подписант получает
одноразовый токен письмом, подписывает только в свою очередь, а после
последней подписи система пишет сертификат в S3 и рассылает его участникам.
Go-гард проверяет запись подписи, Python-аудитор ведёт цепочку хэшей, Node-край
владеет HTTP, SQL, S3, IAM и почтой.

Это не «сервис + kv»: три рантайма, пять внешних систем, два фоновых
консьюмера и отложенное задание-напоминание.

## Компоненты

```
                 ┌────────────────────────────────────┐
 create/activate │ Api (Node)                         │──▶ Postgres: Envelope, Signer
 add signer ────▶│  document → S3, token → mail       │──▶ S3: documents/<id>.txt
 sign(token) ───▶│  order check, hash, publish        │──▶ Keycloak, Mailpit
                 └───────────┬────────────────────────┘
                             │ arcod:q:guard
                             ▼
                 ┌────────────────────────────────────┐
                 │ Guard (Go)                         │──▶ Redis kv:
                 │  domain, digest, checksum, order   │      guard:seen, guard:flagged,
                 └───────────┬────────────────────────┘      guard:last
                             │ arcod:q:guarded
                             ▼
                 ┌────────────────────────────────────┐
                 │ Api.seal (Node job)                │──▶ S3: certificates/<id>.txt
                 │  annotate signer, finalize, mail   │──▶ Mailpit: all signers
                 └───────────┬────────────────────────┘
                             │ arcod:q:audit
                             ▼
                 ┌────────────────────────────────────┐
                 │ Auditor (Python)                   │──▶ Redis kv:
                 │  SHA-256 hash chain, verify        │      audit:<envelope>:<seq>
                 └────────────────────────────────────┘

 activate ──▶ arcod:q:reminders (delayed 6 s) ──▶ Api.remind (Node job)
```

## Компонент → provider

| Компонент | Роль | Provider |
|-----------|------|----------|
| Api (Node) | HTTP, конверты, подписи, сертификат, письма, IAM | postgres, redis (queue), s3, keycloak, mailpit |
| Guard (Go) | проверка домена, длины digest, FNV-контроль целостности, порядка | redis kv, redis queue |
| Auditor (Python) | потребитель аудита, SHA-256-цепочка и её проверка | redis kv (journal), redis queue |
| Postgres | Envelope, Signer | `db` |
| Redis | очередь `guard/guarded/audit/reminders`, счётчики Guard и журнал Auditor | `queue` |
| MinIO/S3 | исходный документ и сертификат | `s3` |
| Keycloak | логины ann/ben; владелец конверта | `idp` |
| Mailpit | приглашения, напоминание, отказ, завершение | `mailpit` |

Внешних систем пять: Postgres, Redis, S3, Keycloak, Mailpit.

## API

| Метод | Путь | Auth | Что делает |
|-------|------|------|------------|
| POST | `/v1/envelopes` | да | конверт, документ в S3, SHA-256 в строку |
| POST | `/v1/envelopes/:id/signers` | да | подписант и его позиция (0..4) |
| POST | `/v1/envelopes/:id/activate` | да | активация, письмо первому, напоминание через 6 с |
| GET | `/v1/invitations/:token` | нет | документ и данные подписанта по одноразовому токену |
| POST | `/v1/invitations/:token/sign` | нет | подпись; 409, если очередь не его или уже подписал |
| POST | `/v1/invitations/:token/decline` | нет | отказ, конверт → declined, письмо владельцу |
| GET | `/v1/envelopes/:id` | да | конверт и подписанты (владелец) |
| GET | `/v1/envelopes/:id/certificate` | да | `text/plain; charset=utf-8` из S3 |
| GET | `/v1/stats/:id` | нет | счётчики Go-гарда (порт 8134) |
| GET | `/v1/audit/:id` | нет | цепочка аудита и `valid` (порт 8135) |

Изоляция: владелец — `ownerId` из токена Keycloak; чужой конверт и чужой
сертификат отвечают 403, анонимное создание — 401. У внешнего подписанта
учётной записи нет: токен и есть capability.

## Запуск

```bash
# из каталога примера
arcod check
arcod build --impl --port 8133
./smoke.sh                 # check + build + compose up + сценарий, в конце PASS
```

Остановка: `arcod run --down --impl` или
`docker compose -f .arcod/build/docker-compose.yml down -v`.

Порты: Api 8133, Guard 8134, Auditor 8135.

`smoke.sh` явно делает `docker compose build`: у compose-образа тег не меняется
при правке `impl`, и `up` без сборки может поднять прошлое тело. На чистой
машине это не нужно, при повторном прогоне — обязательно.

## Сценарий smoke

1. Анонимное создание → 401; конверт → 201, SHA-256 64 hex; чужой читает → 403.
2. Два подписанта: alice (0), bob (1); чужой добавляет → 403.
3. Активация чужим → 403, владельцем → 200; письмо alice; неизвестный токен → 404.
4. bob подписывает первым → 409; alice подписывает → 200; повтор → 409;
   `currentIndex` = 1.
5. bob подписывает → 200; конверт доходит до `completed` через job `seal`.
6. Сертификат: `text/plain`, SHA документа, оба подписанта; чужой → 403.
7. Go-гард: `seen: 2`, `flagged: 0`, `lastHash` 64 hex.
8. Python-аудит: 7 записей, seq с 1, `valid: true`.
9. Отложенное напоминание приходит через 6 с и только пока подписант ждёт.
10. Отказ: конверт → `declined`, письмо владельцу.
11. Mailpit: приглашение, завершение и отказ на месте.

## Опыт использования Arc

**Что получилось.**

- Три рантайма в одном модуле: Go-консьюмер и Python-консьюмер стоят в одной
  цепочке тем, Node-край владеет SQL/S3/IAM/почтой. `check` — 0 ошибок,
  13 предупреждений (W012 — нет примеров, W015 — неиспользованный
  `Unauthorized`).
- Отложенная работа без таймера: `io.queuePublishLater('reminders', …, 6)`
  доставляет сообщение после подписи, job перечитывает состояние и не шлёт
  лишнее. Это ровно документированный обход отсутствия runner'а.
- Межъязыковая очередь: Node публикует `guard`, Go читает и публикует
  `guarded`, Node job завершает конверт, Python читает `audit`. Конверт
  `{payload, attempts}` один для всех.
- Одноразовый токен как capability: публичные `invitation/sign/decline`
  обходятся без Keycloak, а порядок подписантов и повторная подпись
  отсекаются объявленными `Conflict` (409).
- `io.blobPutBytes/io.blobGetBytes` и `file:` с charset отдают сертификат
  байтами, без base64 и JSON-обёртки.

**Чего не хватило (issue).**

- **#89** — два сервиса на одном Postgres одновременно применяют один
  changelog: `CREATE TABLE IF NOT EXISTS arcod_kv` гоняется, второй сервис
  падает с `UniqueViolation pg_type_typname_nsp_index`. Первая версия
  Auditor была на SQL и падала именно так; поэтому журнал аудита переехал в
  Redis kv. Для «Python пишет аудит в Postgres» нужен advisory lock или retry.
- **#90** — Go не может прочитать собственный счётчик: `KV.Incr` пишет в
  сырой ключ, `KV.Get` читает `msg:`. В `stats` приходится делать
  `INCRBY key 0`; нужен raw-getter.
- **#91** — Python-тело не может импортировать stdlib: `import hashlib`
  отвергается. SHA-256 для цепочки аудита написан руками (~100 строк) и
  проверяется только смоуком против Node.
- **#92** — Python не поддерживает `sql + kv` в одном сервисе (A115), хотя
  Node после #63 поддерживает. Поэтому журнал аудита в Redis, а не в Postgres.
- Мелочь: `io.hash` — это scrypt с солью на каждый вызов, для digest документа
  он не годится; SHA-256 в Node взят из модульного `createHash`, что не
  описано в документации тел. Хотелось бы `io.digest('sha256', text)`.

**Ограничения примера.**

- Документ передаётся текстом (до 20 KB); бинарная загрузка через HTTP не
  сделана, хотя S3 хранит байты.
- Срок `expiresAt` проверяется при подписи, но отдельного job на истечение
  нет: отложенный `expire` можно добавить тем же `queuePublishLater`.
- Токены подписантов видны владельцу в `GET /v1/envelopes/:id` (нужно для
  переотправки приглашения); в продакшене лучше возвращать свежую ссылку.
- Аудит читается без авторизации: там только хэши и имена действий.

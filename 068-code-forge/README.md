# 068 — CodeForge

Небольшая платформа хостинга кода с обязательным ревью: репозитории, коммиты
(содержимое файлов в объектном хранилище), pull request'ы, линейный diff,
политика ревью, merge и вебхук в CI. Система трёхъязычная:

- **Api (Node)** — единственная публичная дверь и **единственный писатель
  Postgres**: Keycloak, проверка владельца, коммиты и деревья файлов в S3,
  pull request'ы, merge, письмо о ревью, доставка события в CI.
- **Packer (Go)** — дифф-движок: читает два манифеста коммитов и сами файлы из
  S3, строит построчный LCS-diff, сканирует добавленные строки на секреты и
  запахи, кладёт патч объектом и публикует цифры.
- **Reviewer (Python)** — политика ревью: потребляет отчёт о diff, считает
  риск, выносит pass/warn/blocked, ведёт счётчики в общем key-value и
  публикует вердикт, который применяет Node-финишер.

Это не «сервис + kv»: **три рантайма**, **шесть внешних систем** (Postgres,
Redis, S3, Keycloak, Mailpit, CI-хук) и **четыре консьюмера** (Go diff, Python
review, Node finalize, Node deliver).

## Компоненты

```
 push / openPull / merge / patch        ┌────────────────────────────┐
──────────────────────────────────────▶│ Api (Node)                 │──▶ S3:
                                       │  Keycloak, ownership,      │     commits/<repo>/<commit>/…
                                       │  SQL, letters, CI webhook  │     patches/<pr>.diff
                                       └───────┬───────────▲────────┘
                                               │ pr_diff   │ pr_reviewed
                                               ▼           │
                                   ┌───────────────────────┴──────┐
                                   │ Packer (Go)                  │
                                   │  manifests + files from S3   │
                                   │  LCS diff, secret scan       │
                                   │  patch object + numbers      │
                                   └──────────────┬───────────────┘
                                                  │ pr_diffed
                                                  ▼
                                   ┌──────────────────────────────┐
                                   │ Reviewer (Python)            │
                                   │  risk score, pass/warn/block │
                                   │  counters in Redis           │
                                   └──────────────────────────────┘

 merge ──▶ pr_merged ──▶ Api.deliver ──▶ CI hook (host mock, 503 → retry)
```

Поток одного pull request'а:

1. `POST /v1/repos/:id/commits` пишет дерево коммита: файлы и
   `manifest.json` (пути и число строк) в S3, строку `Commit` в Postgres,
   двигает `Branch.headCommitId`. Новый branch наследует дерево `main`.
2. `POST /v1/repos/:id/pulls` фиксирует два head'а и публикует
   `pr_diff` с ключами манифестов; ответ — `202` и `phase: diffing`.
3. Go **Packer** читает оба манифеста и файлы, считает построчный diff,
   пишет `objects/patches/<prId>.diff` и публикует `pr_diffed` с
   additions/deletions/filesChanged/findings.
4. Python **Reviewer** считает риск: `additions + deletions + 5×files +
   15×findings`, блокирует при найденном секрете, иначе warn при >= 35,
   иначе pass. Счётчики — `forge:reviews` и `forge:blocked`.
5. Node **finalize** пишет `phase/verdict/riskScore/notes/patchKey` и шлёт письмо
   автору. Повторное сообщение видит не-`diffing` и ничего не делает.
6. `POST /v1/pulls/:id/merge` разрешён только для `reviewed` и только
   владельцу репозитория: target branch переезжает на head (fast-forward),
   затем `pr_merged` уходит в CI-хук. `503` от хука — исключение и retry;
   повторный merge — `409`.
7. `GET /v1/pulls/:id/patch` отдаёт объект, который записал Go, байт в байт —
   это доказательство межъязыкового адреса объекта.

## Компонент → provider

| Компонент | Роль | Provider |
|-----------|------|----------|
| Api (Node) | HTTP, IAM, коммиты и деревья в S3, SQL, письма, CI-хук | keycloak, s3, postgres (`db`), redis (queue), mailpit |
| Packer (Go) | diff, secret scan, патч-объект | s3, redis (queue) |
| Reviewer (Python) | политика ревью, счётчики | redis (kv + queue) |
| Postgres | Repo, Branch, Commit, PullRequest | `db` |
| Redis | темы `pr_diff/pr_diffed/pr_reviewed/pr_merged`, счётчики | `queue` |
| S3 (Moto) | деревья коммитов, манифесты, патчи | `s3` |
| Keycloak | ann (владелец) и ben (другая организация) | `idp` |
| Mailpit | письма о ревью | `mailpit` |
| CI hook | внешний сервис на хосте, идемпотентен по prId | `CiHook` (mock :8095) |

Внешних систем шесть. Внутренних HTTP-контрактов между сервисами нет: общение
только через очередь и объекты — так каждый рантайм остаётся заменяемым.

## API

| Метод | Путь | Auth | Что делает |
|-------|------|------|------------|
| POST | `/v1/repos` | да | репозиторий, slug уникален |
| POST | `/v1/repos/:id/commits` | да | коммит: список файлов + дерево |
| POST | `/v1/repos/:id/pulls` | да | pull request → 202 diffing + job |
| GET | `/v1/pulls/:id` | да | состояние, вердикт, цифры, notes |
| GET | `/v1/repos/:id/pulls` | да | список pull request'ов |
| POST | `/v1/pulls/:id/merge` | да | fast-forward merge → 200 |
| GET | `/v1/pulls/:id/patch` | да | `text/x-diff` из S3 |
| GET | `/v1/repos/:id/stats` | да | commits/pulls/open/merged/blocked/additions |
| GET | `/v1/ping` | нет | проба Api (8092), Packer (8093), Reviewer (8094) |

Ошибки: аноним — 401, чужой репозиторий/патч — 403, повторный slug — 409,
merge заблокированного или уже слитого pull — 409, патч ещё не готов — 503
`Unavailable` (объявленная ошибка, не 500).

## Запуск

```bash
arcod check                 # 0 ошибок, 11 W012 (нет examples)
arcod build --impl --port 8092
./smoke.sh                  # check + build + compose + сценарий, в конце PASS
```

Остановка: `arcod run --down --impl` или
`docker compose -f .arcod/build/docker-compose.yml down -v`.

Порты: Api 8092, Packer 8093, Reviewer 8094, CI-хук 8095.

## Сценарий smoke

1. Анонимное создание репозитория → 401; кривой slug → 400; создание → 201;
   повтор slug → 409.
2. Чужой push → 403; путь `../etc/passwd` → 400; два коммита (main и feature).
3. Pull с утечкой: неизвестный source branch → 400; открытие → 202; Python
   блокирует, notes называют `aws-key`, risk 80; merge → 409.
4. Патч из S3: hunks для `app.js` и `config.env`, строка с ключом
   присутствует, чужой пользователь → 403.
5. Чистый pull (docs) → pass, merge → 200, повторный merge → 409.
6. CI-хук: первый вызов 503, retry, второй 200 ровно с этим pull.
7. Mailpit: письма `Review blocked: #1` и `Review pass: #2`.
8. Redis: `forge:reviews = 2`, `forge:blocked = 1` (raw-ключи, их писала Python).
9. S3: манифесты коммитов и два патча в бакете.
10. Stats: 3 коммита, 2 pull, 1 merged, 1 blocked; список pull — 2 строки.

## Опыт использования Arc

**Что получилось хорошо.**

- Три рантайма в одном модуле собираются одной командой; Go- и Python-тела
  получают сгенерированный kit и живут в общем compose без ручной проводки.
- Очередь как единственный интерфейс между рантаймами снимает вопрос
  сериализации: Node публикует JSON, Go читает его как `map[string]any`,
  Python — как dict.
- Один SQL-писатель (Node) полностью снимает гонку миграций #89 и оставляет
  схему читаемой: Go и Python вообще не получают SQL-миграций.
- `io.updateWhere`, `io.aggregate` и `io.count` закрывают статистику без полного скана;
  `file:` с `text/x-diff` отдаёт байты объекта как есть.
- Отложенный retry джобы (Go diff, Node deliver) проверен на реальном 503:
  первый вызов CI-хука падает, второй проходит.

**Чего не хватило** (issue в chubakur/arcod):

- **#95** — в Python публикация называется `io.publish`, в Node/Go —
  `queuePublish`; check молчит, консьюмер уводит сообщение в dead letter.
  Пришлось переписать метод после первого прогона.
- **#88** — Python-сервис не может читать S3, поэтому diff целиком видит только
  Go и Node; Python получает сводку в сообщении. Для политики, которой нужны
  строки, этого мало.
- **#93** — адрес объекта межъязыковой: Node пишет `objects/<key>`, Go читает
  `<key>`. Go-диф читает `"objects/" + key`, а патч пишет с префиксом, чтобы Node
  его нашёл; знание зашито в тела.
- **#94 — закрыт** — `io.actor()` отдаёт `email` из токена, поэтому
  `createRepo` больше не принимает адрес телом: владелец и его почта — это
  подписант. Токен без адреса отвечает `503 Unavailable`, а не создаёт
  репозиторий, письма по которому некуда слать.
- **#76** — Go-сервису по-прежнему нельзя владеть SQL; поэтому все записи в
  Postgres идут через Node, а Go остаётся чистым вычислителем.
- **#90** — счётчики Python (`io.counter`, raw `INCRBY`) Node прочитать не может;
  smoke проверяет их через `redis-cli`.

Обходы, которые стоит знать при чтении кода: ветка наследует дерево `main`
(иначе diff считал бы удалёнными все нетронутые файлы); коммит копирует
неизменённые объекты в своё дерево; merge только fast-forward, без слияния
деревьев.

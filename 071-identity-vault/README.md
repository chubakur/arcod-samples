# 071 — IdentityVault

Сервис аккаунтов: регистрация, вход по паролю, сессии с HMAC-токенами,
сброс пароля письмом и фоновая оценка риска входа. Три рантайма (Node, Go,
Python) и пять провайдеров; Postgres — система записи, Redis — счётчики и
очередь, Mailpit — письма, Go-сервис подписывает токены, мок списка утечек
даёт внешнюю оценку.

## Компоненты

| Компонент | Роль | Provider |
|-----------|------|----------|
| Api (Node) | HTTP-дверь: аккаунты, пароли (scrypt), сессии, письма, счётчики | postgres, redis (queue), mailpit, local (hash, ids), endpoint (Issuer) |
| IssuerService (Go) | HMAC-токен `userId.exp.sig`, проверка подписи и срока | local (hash) |
| RiskService (Python) | Консьюмер `login_attempt`: velocity в Redis, запрос в список утечек, хеш-цепочка вердиктов, публикация `risk_scored` | redis (kv + queue), local (hash), endpoint (LeakApi) |
| Postgres | `User`, `Session`, `Reset`, `LoginEvent` | `sql` |
| Redis | очередь `welcome`, `login_attempt`, `risk_scored`; счётчики `risk:*`, цепочка `risk:chain:last` | `queue`, `kv` |
| Mailpit | письма: приветствие, сброс, смена пароля, алерт | `mail` |
| LeakApi (мок на хосте :9095) | `GET /v1/check/:email` → `{breaches}` | `endpoint` |

Внешних систем пять: Postgres, Redis, Mailpit, Go-подписант и мок списка
утечек. Три фоновых задания: два Node (`welcome`, `applyRisk`) и одно Python
(`score`).

```
             ┌──────────────┐   mail    ┌──────────┐
 register ──▶│              │──────────▶│ Mailpit  │
 login ─────▶│  Api (Node)  │           └──────────┘
 reset ─────▶│              │   sql     ┌──────────┐
             │              │──────────▶│ Postgres │
             └───┬──────┬───┘           └──────────┘
                 │      │  queue
       endpoint  │      └──────────────▶ Redis ──▶ Risk (Python)
                 ▼                         ▲              │
          Issuer (Go)  HMAC                └── risk_scored┘
                 ▲                                        │
                 └──────────── applyRisk (Node) ◀─────────┘
```

## Модель

- Пароль хранится как scrypt-запись `io.hash`; проверка — `io.verify`.
- Сессия — строка `Session` (id, userId, tokenId, expiresAt, ip, risk).
  Токен выпускает Go-сервис: `userId.exp.sig`, где `sig = hmac-sha256`.
  Подписант не хранит состояние; отзыв — удаление строки сессии, поэтому
  `/v1/verify` подтверждает подлинность, а список сессий — право пользоваться.
- Сброс: случайный uuid → `sha256` в `Reset.tokenHash` (в письме только
  исходный токен), TTL 15 минут, одноразовое использование. Успешный сброс
  удаляет все сессии пользователя.
- Риск: каждый вход/неудача публикует `login_attempt`; Python считает
  `10 + 12*ip_hits + 4*user_hits + 20*breaches + 25 (failed)`, пишет
  `risk:chain:last = sha256(prev|userId|score|at)` и публикует `risk_scored`.
  Node-консьюмер `applyRisk` обновляет `User.riskScore`; при `score >= 70`
  ставит `status: review` и шлёт письмо-алерт.

Порог 70 — демонстрационный: адрес с «leak» в моке отдаёт 2 утечки, поэтому
четыре попытки гарантированно переходят порог.

## API

| Метод | Путь | Успех | Ошибки |
|-------|------|-------|--------|
| GET | `/v1/ping` | 200 | — |
| POST | `/v1/register` | 201 | 400 Invalid, 409 Conflict |
| POST | `/v1/login` | 200 | 400 Invalid, 401 Unauthorized, 503 Unavailable |
| POST | `/v1/logout` | 200 | — |
| GET | `/v1/users/:userId/sessions` | 200 | — |
| POST | `/v1/password/request` | 200 | 400 Invalid |
| POST | `/v1/password/confirm` | 200 | 400 Invalid, 404 NotFound, 409 Conflict |
| GET | `/v1/stats` | 200 | — |
| POST | `/v1/issue` (Issuer) | 200 | — |
| POST | `/v1/verify` (Issuer) | 200 | — |

`register` требует email, имя и пароль не короче 8 символов. `requestReset`
отвечает одинаково для известного и неизвестного адреса (без перечисления
аккаунтов). `confirmReset` с использованным/просроченным токеном — 409.

## Запуск

```bash
arcod check                  # 0 ошибок, W012 на пробы
arcod build --impl --port 8092
./smoke.sh                   # мок утечек + compose + сценарий, PASS
```

Порты: Api 8092, Issuer 8093, Risk 8094, мок утечек 9095. Остановка:
`arcod run --down --impl` или `docker compose -f .arcod/build/docker-compose.yml down -v`.

Что проверяет smoke: регистрация и дубликат, короткий пароль, неверный пароль,
вход и проверка токена в Issuer, одна сессия, приветственное письмо, сброс
пароля по токену из письма, одноразовость токена, отказ старому паролю,
риск-консьюмер и алерт, хеш-цепочка в Redis, отсутствие dead letter,
счётчики, logout.

## Опыт использования Arc

**Что хорошо легло.**

- `hash`: `io.hash`/`io.verify` для пароля и `io.digest` для reset-токена и
  хеш-цепочки. Один и тот же вызов в Node и Python даёт одинаковый hex;
  отдельный crypto-пакет не нужен.
- Мультиязычность: Go-сервис с `signer.hmac` подписывает токен, Python-консьюмер
  читает счётчики и публикует вердикт, Node владеет SQL и письмами. Общая
  очередь Redis — один и тот же конверт, dead letter не понадобился.
- `external service` + `endpoint`: Issuer и мок утечек вызываются как
  `io.remote('Issuer', 'issue', …)`, без URL в теле.
- `mail` и consumer: приветствие и алерт уходят из job, запрос не ждёт SMTP.
- `check` поймал A027 (алиас `post` вместо `mail`) и W048 (внешний вызов без
  объявленной ошибки) до сборки.

**Чего не хватило.**

- **#103** — в Node-сервисе с `uses store: sql` и `uses cache: kv` вызов
  `io.counter` падает в рантайме: `TypeError: store.incrby is not a function`.
  Первая версия логина считала неудачи через `cache.counter` и отвечала 500
  на неверный пароль. Обход: счётчики только в Python (Redis-only), а Node
  считает строки `LoginEvent`/`User` через `io.count`. Атомарный лимит
  попыток на стороне Api поэтому не сделан.
- **#104** — своя ошибка (`error InvalidCredentials`) всегда маппится в 500:
  объявить 401 для неё нельзя, приходится использовать встроенное имя
  `Unauthorized` с сообщением `unauthorized`. Для доменных кодов (например,
  `Locked` → 423) места нет.
- **Наблюдение без issue.** Python `io.get`/`io.set` пишут под `msg:`, а
  `io.counter` — по сырому ключу. Это согласовано с Node (#87), но проверить
  цепочку снаружи можно, только зная префикс: smoke читает
  `msg:risk:chain:last` через `redis-cli`. Отдельного «сырого» чтения записи
  в Python-ките нет, и это не мешает работе.
- **Наблюдение без issue.** Go-тело сравнивает HMAC обычным `==`:
  `crypto/subtle` нет в списке импортов, поэтому константное сравнение
  подписи недоступно. Секрет подписанта — константа в теле: у сервиса нет
  чтения переменных окружения (только bind-опции провайдера).

## Ограничения

- Токен нельзя отозвать у подписанта: отзыв — строка сессии, а `/v1/verify`
  отвечает «подпись и срок верны» и после logout. Это осознанно: проверка
  подписи и проверка права — разные вопросы.
- Нет MFA/step-up: `status: review` только помечает аккаунт и шлёт письмо.
- Нет периодической уборки просроченных сессий: список фильтрует по
  `expiresAt`, строки остаются.
- Политика пароля — минимум длины; словарных проверок и истории нет.
- Почта отправляется синхронно в `requestReset` и `confirmReset`; ретраев у
  запроса нет, при недоступном SMTP запрос вернёт 5xx.

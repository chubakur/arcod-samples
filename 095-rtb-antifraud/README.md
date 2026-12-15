# 095 — RTB-биржа рекламы с антифродом и биллингом

Высоконагруженная биржа рекламы: площадка присылает запрос на показ, Go
Bidder читает снимки активных кампаний и счётчики расхода из Redis, фильтрует
по таргетингу и остатку дневного бюджета, проводит аукцион второй цены
(Vickrey) и резервирует цену в Redis. Показ и клик падают в очередь; Python
Antifraud проверяет событие на фрод (слишком быстрый клик, подозрительный
User-Agent, ферма IP, всплеск кликов пользователя) и возвращает вердикт.
Node Api — дверь и единственный писатель SQL/OLAP: фехтует событие, атомарно
переносит деньги из `balanceCents` в `reservedCents` с защитой от овердрафта,
пишет `Charge`, раз в три списания финализирует резервы, складывает валидные
события в ClickHouse и шлёт письмо при фроде или падении бюджета ниже 10%.
Админ закрывает день: Node доводит оставшиеся резервы, формирует подписанный
акт (SHA-256 + HMAC-SHA256) и CSV-выгрузку в S3.

## Компоненты

```
 supply ──POST /v1/bid──▶ Bidder (Go)
                          │  rtb:campaigns / rtb:campaign:<id>
                          │  rtb:spent:<id>:<day>
                          │  вторая цена, резерв цены, rtb:bid:<id>
                          ▼
                    ┌───────────┐  rtb:bid:<id>
 supply ──POST /v1/track──▶ Api (Node) ── Event(pending) + ad_event ──▶ Redis queue
                    │
                    ▼
              Antifraud (Python)  fraud:imp / fraud:ip / fraud:clicks в Redis
                    │ event_verdict (valid 1/0, reasons)
                    ▼
              Api job settleEvent (Node)
                    │  updateWhere pending→validating (фенсинг)
                    │  updateWhere Advertiser balanceCents >= amount
                    │  Charge reserved/declined; раз в 3 — settled
                    │  Campaign.spentCents + письмо Low budget (<10%)
                    │  AdMetric → ClickHouse; письмо Fraud alert
                    ▼
              POST /v1/billing/days (admin)
                    │  остаток reserved → settled
                    │  days/<day>/export.csv + days/<day>/act.json (HMAC)
                    ▼
              PostgreSQL · ClickHouse · MinIO/S3 · Mailpit
```

* **Bidder (Go)** — публичный `POST /v1/bid`. Берёт `rtb:campaigns` (список
  id), читает `rtb:campaign:<id>` (JSON-снимок), фильтрует по `state`,
  placement/country/category, ставке не ниже floor и остатку
  `dailyBudgetCents - spent`. Сортирует по ставке (при равенстве — по id),
  побеждает высшая, платит `min(ставка, max(вторая ставка, floor))`,
  дополнительно цена ограничена остатком бюджета. Пишет
  `rtb:bid:<auctionId>` в Redis с TTL 7 дней и инкрементит
  `rtb:spent:<id>:<day>`.
* **Antifraud (Python)** — консьюмер `ad_event`. Правила:
  `suspicious_ua` (короче 8 символов или маркеры bot/crawler/spider/curl/
  python/headless/phantom/wget), `ip_farm` (третье событие с одного IP за
  день), `fast_click` (клик раньше 500 мс после сохранённого показа по
  аукциону), `behavior_anomaly` (третий клик одного пользователя за день).
  Публикует `event_verdict` с флагом 1/0 и списком причин.
* **Api (Node)** — дверь и единственный писатель SQL: `Advertiser`,
  `Campaign`, `Event`, `Charge`, `Act`; `AdMetric` в ClickHouse; креативы,
  акт и CSV в S3. `track` создаёт pending-`Event` и `ad_event`.
  `settleEvent` фехтит `pending → validating/rejecting` через
  `updateWhere`, резервирует деньги атомарным `updateWhere` с условием
  `balanceCents >= amount` (иначе `Charge declined`), раз в три
  `reserved`-списания переводит их в `settled` и уменьшает
  `reservedCents`. Валидный показ пишет `AdMetric` с
  `idempotencyKey: ad-event:<eventId>`; клик пишет событие с ценой 0.
  `closeDay` (только admin) доводит резервы дня, пишет CSV и подписанный акт
  `days/<day>/act.json` (payload + `digest` sha256 + `signature`
  hmac-sha256), заводит строку `Act`.

## Модель

* `Advertiser` — `balanceCents` (доступно), `reservedCents` (в холде),
  email из токена Keycloak.
* `Campaign` — ставка, дневной бюджет, `spentCents` (оплаченный валидный
  расход), `state`, `lowBudgetAlerted`, креатив в S3 и снимок в Redis.
* `Event` — pending → valid | fraud; `chargeState`: reserved | settled |
  declined | none; `reasons` от антифрода; `occurredAt`/день.
* `Charge` — одна строка на событие (`unique eventId`), `amountCents`,
  `state`: reserved → settled | declined.
* `AdMetric` (ClickHouse) — валидные показы и клики; статистика считает CTR
  и eCPM, уникальных пользователей через `count(distinct userId)`.
* `Act` — дневной акт: счётчики, суммы, digest, signature, ключи в S3.

Поток: `POST /v1/bid` → `POST /v1/track` → `ad_event` → `event_verdict` →
`settleEvent` → `POST /v1/billing/days`.

## API

| Метод | Путь | Кто | Что |
|---|---|---|---|
| GET | `/v1/ping` | все | healthz (Api, Bidder, Antifraud) |
| POST | `/v1/bid` | публичный (Bidder) | `placement`, `country`, `category`, `userId`, `floorCents` |
| POST | `/v1/track` | публичный | `auctionId`, `kind` (impression/click), `ip`, `userAgent`, `occurredAt` |
| POST | `/v1/advertisers` | advertiser | регистрация аккаунта по токену |
| GET | `/v1/advertiser` | advertiser | свой баланс и резерв |
| POST | `/v1/advertisers/:advertiserId/funds` | admin | пополнение `amountCents` |
| POST | `/v1/campaigns` | advertiser | кампания: `name`, `placement`, `country`, `category`, `bidCents`, `dailyBudgetCents`, `creativeHtml` |
| GET | `/v1/campaigns` | advertiser, admin | свои (admin — все) |
| GET | `/v1/campaigns/:campaignId` | владелец, admin | карточка кампании |
| GET | `/v1/campaigns/:campaignId/stats` | владелец, admin | показы/клики/расход/охват, CTR, eCPM из ClickHouse |
| GET | `/v1/events/:eventId` | владелец, admin | состояние события и `chargeState` |
| GET | `/v1/board` | admin | счётчики, суммы Charge, метрики, акты |
| POST | `/v1/billing/days` | admin | закрытие дня `day` (YYYY-MM-DD) |
| GET | `/v1/billing/days/:day/act` | admin | строка акта |
| GET | `/v1/billing/days/:day/export.csv` | admin | CSV-выгрузка из S3 |

Очереди: `ad_event` (Api → Antifraud), `event_verdict` (Antifraud → Api).
Keycloak-пользователи: `ann/ann`, `ben/ben` (advertiser), `ops/ops` (admin).

## Запуск

```bash
arcod check .                  # 0 ошибок, W012 на операции без examples
arcod build --impl .
arcod run --impl --port 8100 . # Api 8100, Bidder 8101, Antifraud 8102
./smoke.sh                     # сборка, compose, сценарий → PASS
arcod run --down --impl .
```

Внешние системы в compose: PostgreSQL, Redis (kv + queue), ClickHouse,
MinIO/S3, Keycloak, Mailpit — шесть.

Smoke проверяет: анонимный `POST /v1/campaigns` → 401, роль admin на борде,
регистрацию (дубль 409), пополнение только админом; три кампании
(DE/fashion 200/500 у ann, DE/fashion 160/400 у ben, US/general 90/200 у ann);
невалидный бид → 400, промах таргетинга по стране → пустой победитель;
аукцион 1 — C1 по второй цене 160; показ u1 валиден и резервирует 160;
клик через 100 мс → `fast_click`, письмо; показы u2/u3 по 160 доводят
списания до трёх — первые 480 ¢ переходят в `settled`, баланс ann 520,
письмо `Low budget`; аукцион 4 ограничен остатком 20 ¢, UA `curl/8.0` →
`suspicious_ua`; аукцион 5 — C2 по floor 100; u-behave: три показа и три
клика, третий клик → `behavior_anomaly`; четвёртый показ C2 на 100 ¢
отклонён по балансу (`declined`), баланс ben остаётся 50; US-кампания C3:
два валидных показа по 20 ¢, третье событие с одного IP → `ip_farm`;
Redis-счётчики `rtb:spent`: C1 500, C2 400, C3 60; статистика C1
3/0/480/3 CTR 0 eCPM 160000, C2 4/2/300/2 CTR 0.5 eCPM 75000, C3 2/0/40/2
eCPM 20000; борд до закрытия 2/3/15/11/4, 780 settled, 40 reserved, 100
declined, 11 метрик; закрытие дня только admin, повтор 409, акт: 9 показов,
2 клика, 4 фрода, 15 событий, 820 settled, 100 declined, подпись; CSV из S3
с событиями и причинами фрода; после закрытия 820 settled, 0 reserved, акт 1,
балансы ann 480 / ben 50. В конце `PASS`.

## Опыт использования Arc

Что получилось:

* Go-биддер без SQL и S3 полностью живёт на Redis: `io.KV.Get` читает
  JSON-снимки, `io.KV.Incr` атомарно резервирует расход, `io.KV.SetValue`
  кладёт `rtb:bid:<id>` с TTL; Node читает тот же ключ через `io.get`
  (общий `msg:`-конверт), а `track` собирает событие из записи Go.
* Python-консьюмер антифрода держит всё состояние в Redis: `io.counter` с
  TTL 86400 для IP и кликов, `io.get/io.set` для времени показа; вердикт
  возвращается в Node-job.
* Фенсинг и идемпотентность на `updateWhere`: `pending → validating`
  отсекает повторную доставку, `balanceCents >= amount` не даёт уйти в
  овердрафт, `Charge.eventId` уникален, а переход `reserved → settled`
  тоже условный.
* `io.digest` + `io.hmac` Node пишут подписанный акт в S3, `io.blobGetBytes`
  отдаёт CSV.
* OLAP-статистика считается из `AdMetric` без вычитки строк: `groupBy kind`,
  `sum(priceCents)`, `count(distinct userId)`.

Чего не хватило и как обошли:

* Остаток бюджета в Redis (`rtb:spent`) увеличивается на аукционе, а
  SQL-расход (`Campaign.spentCents`) — только по валидному событию, поэтому
  фродовый выигрыш оставляет зазор в пейсинге; для демо это принято, в
  продакшене нужен возврат резерва по вердикту.
* Python-кит по-прежнему без OLAP (#150): метрику пишет Node-job.
* В Go-библиотеке нет генератора UUID, id аукциона собран из
  `time.Now().UnixNano()` и `io.KV.Incr("rtb:bidseq")`.

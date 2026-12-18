# 060-trip-orchestrator — продажа поездок с сагой и компенсациями

Система продаёт пакетные поездки: перелёт + отель + страховой сбор. Заказ
проходит через **сагу** из четырёх шагов, и любая неудача после первого шага
раскатывается назад: отель отпускается, перелёт отпускается, место в оффере
возвращается. Деньги считает Python, суточные счётчики — Go-консьюмер, ваучер
лежит в S3, письмо уходит отдельным консьюмером.

## Компоненты

```
                 Keycloak (вход)
                        |
   клиент ── HTTP ──> Trips (Node, :8096) ── SQL ──> Postgres
                        |  |  |
                        |  |  +── S3 (ваучер)
                        |  +───── Mailpit (письмо, через консьюмер)
                        +──────── Redis: очередь bookings / payments / notifications
                        |
                        +── endpoint ──> supplier mock (:8099 на хосте)
                        |                 /flight/hold, /flight/release,
                        |                 /hotel/hold, /hotel/release,
                        |                 /pay/charge, /pay/refund
                        |
                        +── endpoint ──> Pricing (Python, :8098) — цена и скидка
                        +── endpoint ──> Ledger (Go, :8097) — счётчики дня в Redis
```

### Компонент → provider

| Компонент | Что это | Provider Arcod |
|---|---|---|
| Офферы и поездки | Postgres 16 | `sql` → `postgres` |
| Очередь саги, платежей, писем | Redis 7 | `queue` → `redis` |
| Суточные счётчики Go-леджера | Redis 7 | `kv` → `redis` |
| Ваучеры | S3 (moto) | `blob` → `s3` |
| Вход покупателей и админа | Keycloak 26 | `identity` → `keycloak` |
| Письма | Mailpit | `mail` → `mailpit` |
| Авиакомпания, отель, платёжный шлюз | host-мок на Node | `endpoint` (external service) |
| Прайсер | Python 3, stdlib | `language: python` |
| Леджер | Go | `language: go` |

Внешних систем шесть: Postgres, Redis, S3, Keycloak, Mailpit и платёжно-поставочный
мок (он же три «вендора»). В docker-compose пять контейнеров плюс три сервиса
приложения; мок живёт на хосте, как настоящий вендорский sandbox.

## Сага

```
holdFlight ──> holdHotel ──> charge ──> confirm
    |              |            |          |
 dropFlight     dropHotel     refund    voidVoucher
```

* **holdFlight** — одним guarded-шагом `updateWhere(Offer, {seatsLeft: {gte: guests}},
  {seatsLeft: {inc: -guests}})` забирает места, затем просит у авиакомпании
  hold. Поставщик ответил 5xx — места возвращаются тем же guarded-шагом, шаг
  падает, сага компенсирует уже сделанное.
* **holdHotel** — то же для комнаты; отель может ответить 503.
* **charge** — платёжный шлюз. Отказ карты приходит HTTP 200 со
  `status: "declined"` — это бизнес-ответ, шаг всё равно падает.
* **confirm** — пишет текст ваучера в S3, переводит поездку в `confirmed` и
  публикует `payments` (для Go-леджера) и `notifications` (для письма).
* Компенсации идут в обратном порядке: `refund` → `dropHotel` → `dropFlight`;
  `dropFlight` единственный возвращает места, поэтому двойного возврата нет.

Отдельный консьюмер `sendConfirmation` шлёт письмо с retry: падение почты не
откатывает оплаченную поездку. Go-консьюмер `record` складывает в Redis
`pay:count:<day>` и `pay:amount:<day>`; край читает их для плитки «сегодня
осело».

## API

| Метод и путь | Кто | Что делает |
|---|---|---|
| `GET /v1/offers` | все | каталог офферов |
| `POST /v1/offers` | admin | открыть оффер (уникальность destination+hotel) |
| `POST /v1/quote` | вход | цена через Python: сбор 7%, скидка 5% от трёх гостей |
| `POST /v1/trips` | вход | создать поездку, опубликовать `bookings`, ответ 201 |
| `GET /v1/trips` | вход | только свои поездки |
| `GET /v1/trips/:id` | владелец/admin | одна поездка |
| `GET /v1/trips/:id/voucher` | владелец/admin | текст ваучера из S3, `text/plain` |
| `GET /v1/stats` | admin | count + sum по SQL и счётчики Go-леджера |
| `GET /v1/dead` | все | dead letter очередей |
| `POST /v1/internal/trips/:id/{hold-flight,drop-flight,hold-hotel,drop-hotel,charge,refund,confirm,void-voucher}` | admin | шаги саги; сага зовёт их in-process, HTTP закрыт ролью |

## Запуск

```bash
arcod check
arcod build --impl --port 8096
docker compose -f .arcod/build/docker-compose.yml up -d --wait
./smoke.sh          # делает всё сам: build, compose up, мок, проверки, PASS
```

Порты: край 8096, Go-леджер 8097, Python-прайсер 8098, мок поставщиков 8099.
Остановка: `arcod run --down --impl` или
`docker compose -f .arcod/build/docker-compose.yml down -v`.

`smoke.sh` проверяет: анонимный 401, 403 на чужую роль, дубликат оффера 409,
цену Python (209720 и 299880), успешную сагу (refs `FL-`/`HT-`/`PM-`, ваучер из
S3), возврат мест, письмо в Mailpit, счётчик Go за сегодня, отель 503 →
компенсация перелёта и мест, отказ карты → компенсация обоих holds, статистику,
пустой dead-letter.

## Опыт использования Arc

**Что хорошо.** Сага — сильная конструкция: шаги, retry и обратная
компенсация живут в рантайме, тела остаются обычными функциями, а
`role: admin` на шагах закрывает их от клиента, не мешая внутреннему вызову.
Guarded-`updateWhere` с `{inc}` действительно атомарен: два параллельных
заказа на последние места не могут оба списать место. Внешний сервис одним
`endpoint` на три вендора и три разные базы путей — удобно для sandbox-мока.
`file:` на op отдаёт байты S3 с нужным content-type и именем файла.

**Чего не хватило.**

* **`io.incr` на postgres не работает** — [#79](https://github.com/chubakur/arcod/issues/79):
  в сгенерированном `store.entityIncr` используется `q(field)`, а в области
  видимости есть только `pq()` → `q is not defined` в компенсации `dropFlight`.
  Обошли `updateWhere(..., { inc })` — он и так атомарный; на sql-`incr` не
  полагаемся.
* **У саги нет хука на терминальный исход** — [#80](https://github.com/chubakur/arcod/issues/80).
  Job с `saga:` не имеет тела, а результат `{status: "compensated"}` остаётся
  внутри рантайма. Каждый шаг и каждая компенсация сами пишут `status` в
  поездку; если процесс умер до первой записи, строка навсегда останется
  `pending`. Нужен либо `on failure` у job, либо наблюдаемый итог саги.
* **Шаг саги обязан быть HTTP-операцией (#121).** Внутреннего `internal op` нет,
  поэтому шаги приходится публиковать как `auth op … roles: admin` и надеяться,
  что клиент не дёрнет их напрямую. Для саги это основной эргономический
  недостаток.
* **`file:` не принимает параметры media type** — [#81](https://github.com/chubakur/arcod/issues/81):
  `text/plain; charset=utf-8` отвергается на `check`, хотя это валидный тип;
  пришлось писать `text/plain`.
* **Go-сервис** получил W050 «нет тела» и W011 «queue не используется», хотя
  `impl/Ledger/record.go` собран и консьюмер работает (см.
  [#69](https://github.com/chubakur/arcod/issues/69)). Go-консьюмер по-прежнему
  не читает sql/blob ([#76](https://github.com/chubakur/arcod/issues/76)) — поэтому
  в очередь уходят только сумма и день, а сам леджер живёт в kv.
* Одно имя операции в двух сервисах снова приписало тело чужому рантайму:
  `Trips.quote` → A105 «Pricing is python, but impl/quote.mjs is a node body».
  Переименовали в `priceTrip`; подтверждение в
  [#78](https://github.com/chubakur/arcod/issues/78).
* A097 на `where: { status: 'confirmed' }` в этом проекте **не** сработал
  (check: 0 errors), хотя [#70](https://github.com/chubakur/arcod/issues/70)
  остаётся открытым — комментарий с примером добавлен.

**Ограничения примера.** Отмена подтверждённой поездки не реализована; повторная
доставка сообщения после падения процесса между hold и записью `flightRef`
может списать места дважды (нужен idempotency-ключ на стороне оффера); окно
между записью ваучера и сменой статуса оставляет сиротский объект в S3. Мок
карты отказывает по сумме > 500000 центов — так детерминированно
воспроизводится отказ.

## Обновление 18.12.2026

Закрыты и проверены: #79 (`io.incr` на postgres), #80 (у саги есть нативный
хук на терминальный исход), #71/#76/#82 (Python/Go-консьюмеры и ключи тел
`<service>/<op>`), #83 (дефолты параметров), #12 (cron/every у job).

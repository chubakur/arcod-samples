# 061 — Tax invoice clearing house

Клиринг электронных счетов-фактур: компания загружает пакет счетов одним
JSON-массивом, край считает НДС по ставке страны, кладёт байты в S3, а Go
валидатор перечитывает объект из S3 и проверяет каждую строку и заявленные
итоги. Принятый пакет регистрируется в налоговом шлюзе, квитанция пишется в
S3, письмо уходит через Mailpit, а два фоновых консьюмера (Go — архив
объекта, Python — аудит принятых пакетов) дочитывают события из Redis.

## Компоненты

```
                       ┌──────────────┐
   browser / curl ───▶ │  Api (Node)  │ ── Postgres: Company, Batch, Invoice
                       │  Keycloak    │ ── Redis: queue + kv
                       │  Mailpit     │ ── S3: batch object, receipt
                       └──────┬───────┘
                              │ HTTP: POST /v1/validator/validate
                              ▼
                       ┌──────────────┐
                       │Validator(Go) │ ── S3: read object by key
                       │ archive job  │ ── Redis kv: fingerprint
                       └──────────────┘
                              ▲
                              │ queue: fingerprints
                       ┌──────┴───────┐
                       │ Api (Node)   │
                       └──────┬───────┘
                              │ queue: accepted
                              ▼
                       ┌──────────────┐
                       │ TaxDesk (Py) │ ── Redis kv: audit counters
                       │ audit job    │ ── HTTP: rate table / audit
                       └──────────────┘

   Api ── HTTP ──▶ tax authority mock (host:8099)
```

## Компонент → provider

| Компонент | Язык | Provider / система | Что делает |
|---|---|---|---|
| `Api` | Node | `postgres` | Company, Batch, Invoice; уникальный tax id |
| `Api` | Node | `redis` (queue) | `fingerprints`, `accepted`; dead-letter |
| `Api` | Node | `s3` | объект пакета `batches/<id>.json`, квитанция `receipts/<id>.txt` |
| `Api` | Node | `keycloak` | вход, роли, `admin` для stats |
| `Api` | Node | `mailpit` | письма «принят» / «отклонён» |
| `Api` | Node | `endpoint` | налоговый шлюз (мок на хосте) |
| `Validator` | Go | `s3` | читает объект по ключу, пересчитывает НДС |
| `Validator` | Go | `redis` (queue) | консьюмер `archive` на `fingerprints` |
| `Validator` | Go | `redis` (kv) | `msg:fingerprint:<batchId>` = ключ объекта |
| `TaxDesk` | Python | `redis` (kv) | ставки стран НДС, счётчики аудита |
| `TaxDesk` | Python | `redis` (queue) | консьюмер `auditAccepted` на `accepted` |

Плюс `postgres`, `redis`, `s3` (moto), `keycloak`, `mailpit` и мок
налогового шлюза — **шесть внешних систем** и **три рантайма**.

## API

| Метод | Путь | Роль | Назначение |
|---|---|---|---|
| POST | `/v1/companies` | любая авторизованная | создать компанию; ставка НДС приходит из Python |
| GET | `/v1/companies` | любая | свои компании, admin — все |
| POST | `/v1/batches` | владелец компании | загрузить `{companyId, invoicesJson}` |
| GET | `/v1/batches` | любая | свои пакеты, admin — все |
| GET | `/v1/batches/:id` | владелец/admin | состояние пакета |
| GET | `/v1/batches/:id/receipt` | владелец/admin | `text/plain` квитанция из S3 |
| GET | `/v1/batches/:id/fingerprint` | владелец/admin | ключ, записанный Go-консьюмером |
| GET | `/v1/stats` | admin | SQL-счётчики + счётчики Python-аудита |
| GET | `/v1/dead` | публично | dead-letter обоих топиков |

`invoicesJson` — строка с JSON-массивом `[{"number":"A-1","netCents":10000}]`.
НДС строки = `round(netCents * vatRateBps / 10000)`; итоги пакета — сумма строк.

## Запуск

```bash
cd 061-tax-invoice-clearing
arcod check
arcod build --impl --port 8097
docker compose -f .arcod/build/docker-compose.yml up -d --build
./smoke.sh
```

`smoke.sh` сам делает `check`, `build --impl`, поднимает compose и мок
налогового шлюза, прогоняет HTTP-сценарии и заканчивается `PASS`. Для
проверки на чистом компиляторе:

```bash
ARCOD_JS=/tmp/arcod-verify/bin/arcod.mjs ./smoke.sh
```

Остановка: `docker compose -f .arcod/build/docker-compose.yml down -v`.

## Опыт использования Arc

Что сработало:

- `check`: 0 ошибок, только `W012` (у операций нет примеров).
- Три рантайма в одном модуле: Node — HTTP и SQL, Go — S3 и очередь, Python —
  ставки и консьюмер. Python-консьюмер с `uses calcs: kv` + `uses events: queue`
  работает (проверка закрытого #71).
- Go читает объект, который записал Node, и публикует вердикт; Python-консьюмер
  считает аудит; оба счётчика видны через HTTP.
- `file: "text/plain", "receipt.txt"` отдаёт байты S3 с `content-type`, а не
  JSON-обёртку (закрытые #53/#81).
- `io.aggregate`/`io.count` дают плитки stats без полного скана в теле.

Чего не хватило и что пришлось обходить:

- **Node-консьюмеры и саги не запускаются** в этой сборке: тела лежат под
  `impl/<Service>/<op>`, а `queueSourceFor` ищет ключ по имени операции, поэтому
  `CONSUMERS` пуст; у саги `OWN_OPS` тоже пуст. Issue #82. Из-за этого
  валидация и регистрация в шлюзе сделаны синхронно в `createBatch`, а
  фоновыми остались Go- и Python-консьюмеры.
- **Go-клиент S3 не добавляет префикс `objects/`**, который добавляет Node:
  `BlobGet(key)` не находит объект, записанный Node. Обход — читать
  `objects/ + key`. Это регресс закрытого #76 (переоткрыт).
- **Поле записи `status` рантайм считает исходом HTTP-операции**: возврат
  пакета со `status: "rejected"` даёт 500 «answered outcome rejected». `check`
  это уже не ловит (#70 закрыт), но рантайм ведёт себя так же. Обход — поле
  `phase`; issue #84.
- **Значения по умолчанию у параметров не применяются**: `currency: string = "EUR"`
  всё равно попадает в обязательные, запрос без него — 400. Обход — `string?` и
  значение в теле; issue #83.
- **Go: одно тело — один файл с именем операции.** Если в `validate.go` лежат
  `opValidate` и `opArchive`, эмиттер добавляет стаб для `archive` и получается
  `opArchive redeclared`. Issue #85.
- **`build --impl` не падает на `W050`**: при несовпадении имени файла
  собирается образ со стабом 501, ошибка видна только в рантайме. Хотелось бы
  ошибку сборки; issue #85.
- Go-сервис с `store: sql` умеет только kv-фасад, а не сущности; поэтому
  вердикт идёт через Redis, а не в таблицу. Это ограничение, не баг.

## Проверки smoke

Сценарии: анонимный 401; ставки DE/FR/ZZ; уникальный tax id (409); загрузка
пакета (суммы 35000/6650/41650); квитанция `text/plain`; чужой пакет 403;
Go-консьюмер `fingerprint`; Python-аудит 1 пакет / 6650; отклонение за
дубликат номера; отказ налогового шлюза по `BADS`; 400 на битый JSON и пустой
массив; письма в Mailpit; stats admin/customer; dead-letter пуст. В конце —
`PASS`.

## Обновление 18.12.2026

Закрыты и проверены: #82 (Node-консьюмеры и шаги саги подключаются при ключах
`<service>/<op>`), #83 (дефолты параметров), #84 (доменный `status` записи не
считается HTTP-исходом), #71/#76 (Python-job и Go-blob), #39 (общий `impl/lib`).

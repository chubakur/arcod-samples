# 102 — Museum loans: выставки, проверка сохранности и страхование

Музей выдаёт экспонаты на выездные выставки. Администратор заводит предметы
искусства (стоимость, хрупкость, требование к климату короба), регистраторы
оформляют заявки на выдачу с городом назначения, километражем, сроком и
температурой в транспортировочном коробе. Node Api — дверь и единственный
писатель MySQL: проверяет доступность предмета, пишет снапшоты предмета и
заявки в S3 и публикует loan_requested. Go Conservator читает снапшоты,
заново проверяет доступность, лимиты для хрупких предметов (30 дней, 500 км)
и климатический коридор короба, клеймит заявку в Redis KV и публикует
loan_assessed. Python Actuary зовёт внешнего страховщика Insurer за
базисными пунктами риска, суточной ставкой и базовой премией, считает премию
и налог, пишет CSV-полис и строку LoanMetric в ClickHouse, публикует
loan_decided. Node job finalizeLoan фенсит заявку
pending -> insured/rejected, создаёт строку InsurancePolicy, обновляет
счётчики экспоната и шлёт письмо заёмщику.

## Компоненты

~~~
 registrar ──POST /v1/loans──▶ Api (Node)
                               │ find Artifact(code), snapshot artifacts/<code>.json
                               │ loans/<id>.json, Loan pending
                               │ loan_requested
                               ▼
                        Conservator (Go)
                               │ читает loans/<id>.json и artifacts/<code>.json
                               │ available, дни/км для хрупких, климат короба
                               │ KV.Claim(assess:<loanId>)
                               │ assessments/<loanId>.json
                               │ loan_assessed (approved / rejected)
                               ▼
                        Actuary (Python)
                               │ POST /v1/quote (Insurer, внешний HTTP)
                               │ policies/<id>.csv + policies/<id>.json
                               │ LoanMetric → ClickHouse
                               │ loan_decided
                               ▼
                        Api job finalizeLoan (Node)
                               │ pending -> insured/rejected (fence)
                               │ InsurancePolicy + Artifact counters + mail
                               ▼
 MySQL · Redis (cache+queue) · MinIO/S3 · Keycloak · Mailpit ·
 ClickHouse · Insurer (мок на хосте :9098)
~~~

### Компонент → provider

| Компонент | Язык | Provider / внешняя система | Где живёт |
|---|---|---|---|
| Api — экспонаты, заявки, MySQL, S3, письма | Node.js | sql → MySQL 8, blob → S3 (MinIO), mail → mailpit, identity → Keycloak, olap → ClickHouse, queue → Redis, ids | service |
| Conservator — доступность, лимиты хрупких, климат | Go | queue → Redis, blob → S3, kv → Redis | service-conservator |
| Actuary — премия, налог, CSV-полис, метрика | Python | queue → Redis, blob → S3, olap → ClickHouse, Insurer → HTTP | service-actuary |
| Insurer — риск, ставка и базисная премия | mock | endpoint → http://localhost:9098 | mocks/insurer.mjs |

В docker-compose семь внешних систем: **MySQL**, **Redis** (KV и очередь),
**MinIO/S3**, **Keycloak**, **Mailpit**, **ClickHouse** и мок **Insurer**
(хост-процесс, как и остальные внешние HTTP-моки в этом репозитории).

## Модель и расчёт

- Artifact: code (ART-NNN), title, artist, valueCents, fragile,
  requiresClimate, minTempC, maxTempC, available, счётчики loans,
  insuredCents.
- Loan: number (LOAN-NNNN), borrowerEmail, borrowerName, artifactCode,
  destinationCity, distanceKm, days, crateTempC, state (pending / insured /
  rejected), reason, суммы, ключи S3.
- InsurancePolicy: строка по insured-заявке (уникальна по loanId), policyNo,
  quoteNo, csvKey, суммы покрытия и премии.
- LoanMetric: loanId, artifactCode, destinationCity, days, distanceKm,
  coverageCents, premiumCents, taxCents, totalCents, state, recordedAt —
  пишет Python Actuary с idempotencyKey.

Go Conservator отклоняет заявку с причиной: artifact_missing,
artifact_unavailable, too_long (срок > 90 дней), too_far (> 2000 км),
fragile_too_long (хрупкий > 30 дней), fragile_too_far (хрупкий > 500 км),
climate_out_of_range (температура короба вне коридора предмета).

Расчёт Actuary (целочисленно, округление половин вверх):

- riskCents = valueCents * riskBps / 10000 (BPS от Insurer);
- premiumCents = baseCents + riskCents + days * perDayCents;
- taxCents = premiumCents * 200 / 1000 (20%);
- totalCents = premiumCents + taxCents.

## API

| Метод | Путь | Роль | Что делает |
|---|---|---|---|
| POST | /v1/artifacts | admin | предмет: code, title, artist, valueCents, fragile, requiresClimate, min/maxTempC; 409 на дубль |
| GET | /v1/artifacts | registrar, admin | список предметов |
| GET | /v1/artifacts/:code | registrar, admin | предмет по коду |
| POST | /v1/artifacts/:artifactId/retire | admin | вывести предмет из выдачи (200, available=false, снапшот обновлён) |
| POST | /v1/loans | registrar | заявка: number LOAN-NNNN, email, имя, artifactCode, город, км, дни, температура короба |
| GET | /v1/loans/:loanId | registrar, admin | заявка |
| GET | /v1/loans/:loanId/policy.csv | registrar, admin | CSV-полис insured-заявки, 404 у rejected |
| GET | /v1/board | admin | счётчики SQL и ClickHouse |
| GET | /v1/ping | public | health (у каждого сервиса свой порт) |

Ошибки: 400 Invalid (валидация, неизвестный предмет), 401 Unauthorized,
403 Forbidden, 404 NotFound, 409 Conflict (дубль кода/номера, повторный
retire, заявка на выведенный предмет).

## Запуск

~~~bash
# 1. внешний Insurer (порт 9098)
node mocks/insurer.mjs 9098 &

# 2. проверка, сборка, запуск
arcod check
arcod build --impl
arcod run --impl --port 8116

# 3. end-to-end проверки
./smoke.sh
~~~

Остановка: arcod run --down --impl или
docker compose -f .arcod/build/docker-compose.yml down -v.

## Опыт использования Arc

- Модель «предмет → заявка → полис» укладывается в один .arc-файл без
  ручного SQL: три таблицы, два уникальных ключа и уникальный loanId в
  полисе описываются декларативно.
- Go Conservator читает снимки из S3 через io.BlobGet, клеймит заявку через
  io.KV.Claim/Release и публикует результат в Redis-очередь; булевы поля,
  сроки и климатический коридор проверяются без внешних пакетов.
- Python Actuary зовёт внешний HTTP-сервис через io.remote, собирает CSV
  штатным csv.writer и пишет LoanMetric в ClickHouse через olapAppend с
  idempotencyKey.
- Node job finalizeLoan с updateWhere по { id, state: 'pending' }
  гарантирует ровно одну строку InsurancePolicy, один инкремент счётчиков и
  одно письмо при повторной доставке.
- arcod check — 0 ошибок (11 W012), smoke.sh — PASS: 3 экспоната, 4 заявки
  (2 insured: 242400 и 88680 центов; 2 rejected: fragile_too_long и
  climate_out_of_range), 2 полиса, 331080 центов суммарно, 4 строки
  LoanMetric, 2 обращения к Insurer.
- Открытых пробелов, мешавших сборке или прогону, не выявлено: все нужные
  типы, эффекты, генераторы и провайдеры уже есть в Arcod.

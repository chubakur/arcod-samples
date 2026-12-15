# 093 — Страховые требования (FNOL)

Платформа урегулирования страховых случаев: агент заводит полис, держатель
подаёт первое извещение о случае (FNOL), загружает фото/документы в S3,
отправляет черновик. Node замораживает снимок требования, полиса и истории
обращений в S3; Go FraudGuard считает риск по сумме, типу случая, повторным
обращениям, давности и доказательствам; Python Reserver считает резерв
(покрытие минус франшиза, не выше суммы требования) и график выплат CSV;
Node финализирует: для низкого/среднего риска вызывает внешнего ассистента,
оплачивает рассрочку через платёжный мок, пишет Payment, письмо держателю и
строку убыточности в ClickHouse. Высокий риск останавливается в
`investigation` без выплаты.

## Компоненты

```
  POST /v1/policies, /claims, /evidence, /submit
 adjuster / policyholder ───────────────┐
                                        v
                                  ┌──────────┐   claims/<id>/snapshot.json
                                  │ Api      │─────────────────────────────> ┌─────────┐
                                  │ (Node)   │  policy/claim/payment SQL      │  MinIO  │
                                  └────┬─────┘  evidence/<id>/* в S3          │   S3    │
                                       │ claim_filed                          └────┬────┘
                                       v                                           │
                                  ┌──────────┐  читает snapshot, пишет screening   │
                                  │ Guard    │<───────────────────────────────────┘
                                  │  (Go)    │  screening/<id>.json -> S3
                                  └────┬─────┘───────────────> S3
                                       │ claim_screened
                                       v
                                  ┌──────────┐  читает snapshot/screening
                                  │ Reserver │<──────────── S3
                                  │ (Python) │  reserves/<id>.json + .csv -> S3
                                  └────┬─────┘───────────────> S3
                                       │ claim_reserved
                                       v
                                  ┌──────────┐  SQL: claims, payments;
                                  │ Api      │  OLAP: LossMetric
                                  │ (Node)   │──> PostgreSQL / ClickHouse
                                  └──┬───┬───┘
                           Assessor / Payments   mail.send
                                     v                v
                              ┌────────────┐      ┌─────────┐
                              │ services   │      │ Mailpit │
                              │ mock :9096 │      └─────────┘
                              └────────────┘
```

* **Api (Node)** — дверь и единственный писатель SQL: полисы, требования,
  выплаты; байты доказательств в S3; снимок и запуск цепочки. Job
  `finalizeClaim` читает CSV рассрочки, зовёт Assessor и Payments, пишет
  `Payment`, письмо и `LossMetric`. Высокий риск — `investigation` без выплаты.
* **Guard (Go)** — консьюмер `claim_filed`. Читает снимок из S3, считает баллы:
  `high_amount` (> 300000 ¢) +40, `fire_incident` +20 / `theft_incident` +15,
  `repeat_claimant` (≥2 прошлых) +30 / `prior_claim` (1) +10, `no_evidence` +25,
  `over_limit` +15, `late_report` (>30 дней) +20. Порог: `low` < 30,
  `medium` < 60, `high` ≥ 60. Пишет `screening/<id>.json`, публикует
  `claim_screened`.
* **Reserver (Python)** — консьюмер `claim_screened`. Считает
  `reserve = max(0, min(amount, coverageLimit) - deductible)`; при `high`
  payable = 0, иначе payable = reserve. Делит payable на 2 рассрочки при
  сумме ≥ 50000 ¢ или на 1; пишет `reserves/<id>.json` и `.csv`
  (`claimId,policyNo,installment,dueDate,amountCents`), публикует
  `claim_reserved`.

## API

| Метод | Путь | Кто | Что |
|---|---|---|---|
| GET | `/v1/ping` | все | healthz |
| POST | `/v1/policies` | adjuster | полис: `policyNo`, `holderEmail`, `product`, лимит, франшиза, премия |
| GET | `/v1/policies/:policyId` | adjuster, policyholder, auditor | карточка полиса (чужой держатель — 403) |
| POST | `/v1/policies/:policyId/claims` | policyholder | создать черновик требования |
| POST | `/v1/claims/:claimId/evidence` | policyholder | загрузить фото/PDF (base64 в `content`) в S3 |
| POST | `/v1/claims/:claimId/submit` | policyholder | снимок в S3 и старт цепочки |
| GET | `/v1/claims/:claimId` | policyholder (своё), adjuster, auditor | карточка требования |
| GET | `/v1/claims/:claimId/schedule.csv` | adjuster, auditor | CSV рассрочки из S3 (написан Python) |
| GET | `/v1/board` | adjuster, auditor | полисы/требования/выплаты/резерв/выплачено/метрики |

Один полис на `policyNo` (повтор — 409). Полис создаёт только adjuster,
требование и доказательства — только держатель этого полиса. Отправка без
доказательства — 400. Один `Payment` на `(claimId, installment)`.

## Запуск

```bash
# компилятор: свежий checkout chubakur/arcod
node /path/to/arcod/bin/arcod.mjs check .
node /path/to/arcod/bin/arcod.mjs build --impl .
node /path/to/arcod/bin/arcod.mjs run --impl --port 8090 .
# Api 8090, Guard 8091, Reserver 8092, mock сервисов 9096
ARCOD_JS=/path/to/arcod/bin/arcod.mjs ./smoke.sh
node /path/to/arcod/bin/arcod.mjs run --down --impl .
```

Пользователи Keycloak: `adj1/adj1` (adjuster), `holder1/holder1`,
`holder2/holder2` (policyholder), `aud1/aud1` (auditor). Мок `services:9096`
отдаёт `POST /v1/assess` и `POST /v1/pay`, журнал вызовов — `GET /v1/log`.

Smoke поднимает семь систем и проверяет: границы ролей и 401/403/404/409/400;
полис `P-1001` (лимит 500000, франшиза 25000); низкий риск — требование
120000 ¢ с фото, `water`, Go ставит `low`; Python: резерв 95000 ¢, две
рассрочки по 47500 ¢, CSV в S3; ассистент вызван один раз, платёжный мок —
дважды; письмо `Claim P-1001 paid`; высокий риск — 400000 ¢, `fire`, прошлое
требование: score 70, `high`, состояние `investigation`, payable 0, выплат
нет, письмо `under review`; борд: 1 полис, 2 требования, 2 платежа,
1 оплаченное, резерв 470000 ¢, выплачено 95000 ¢, 2 метрики ClickHouse.
В конце `PASS`.

### Компонент → provider

| Компонент | Provider |
|---|---|
| Api | `sql` → PostgreSQL, `queue` → Redis, `blob` → MinIO/S3, `mail` → Mailpit, `identity` → Keycloak, `olap` → ClickHouse, `ids` → local, `endpoint` → Assessor/Payments |
| Guard | `queue` → Redis, `blob` → MinIO/S3 |
| Reserver | `queue` → Redis, `blob` → MinIO/S3 |
| services (mock) | отдельный контейнер из корневого `compose.override.yml`, имя `services:9096` |

Внешние системы в compose: PostgreSQL, Redis (queue), MinIO/S3, Keycloak,
Mailpit, ClickHouse и мок ассистента/платежей — семь. Корневой
`compose.override.yml` теперь копируется `build --impl` сам. `arcod check` —
0 ошибок (12 W012). Три рантайма: Node Api, Go Guard, Python Reserver.

## Опыт использования Arc

Что получилось:

* Три рантайма в одном модуле: Node — дверь и SQL, Go — антифрод-скоринг из
  S3, Python — резерв и CSV-рассрочка; чек `A093` сразу поймал одинаковые
  имена helper-функций в разных телах Node (переименованы).
* `bytes(min: 1, max: 2mb)` проходит на реальном фото: тело декодирует base64
  и кладёт байты в S3 через `io.blobPutBytes`, ключ дописывается в
  `list<string>` записи Claim.
* Корневой `compose.override.yml` подхватывается сборкой без ручного `cp`;
  мок ассистента/платежей живёт на общей сети compose и доступен как
  `http://services:9096` из `io.remote`.
* `mailSend` с одним адресом работает из job; `io.olapAppend` пишет
  `LossMetric` в ClickHouse, `io.olapSelect` считает метрики на борде.
* Go-тела на новой сигнатуре с `actor`; `encoding/csv` не понадобился, но
  allowlist проверен отдельно. Python импортирует `csv`, `json`, `datetime`.
* `arcod check` — 0 ошибок, `arcod build --impl` — успешно, `smoke.sh` — PASS
  на чистом компиляторе `origin/main` (`7b98fa7`).

## Чего не хватило

* `bytes`-параметр приходит в JSON как base64-текст; тело само декодирует
  его через `Buffer.from(..., 'base64')`, а объявленный `max` считается по
  длине base64-строки. Пришлось держать декодирование и проверку размера в
  `uploadEvidence` — [#134](https://github.com/chubakur/arcod/issues/134).
* У `io.olapAppend` нет ключа идемпотентности: `finalizeClaim` защищён
  состоянием Claim, но повтор после append и до update даст дубль
  `LossMetric` в ClickHouse — [#118](https://github.com/chubakur/arcod/issues/118).

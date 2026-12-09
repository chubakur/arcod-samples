# Журнал фидбека в arcod

Каждая жалоба/предложение из этого репозитория — issue в
[`chubakur/arcod`](https://github.com/chubakur/arcod/issues). Закрытый issue —
это заявление, а не доказательство: перед новым проектом автоматизация
перепроверяет закрытые на **чистом состоянии** (свежий checkout arcod, без
`.arcod/build` и старых контейнеров) и только потом ставит `fixed`.

| Issue | Что | Воспроизведение | Статус | Проверено |
|-------|-----|-----------------|--------|-----------|
| [#2](https://github.com/chubakur/arcod/issues/2) | `arcod run --down` пересобирает проект, падает без `--impl`, чистит `.arcod/build` | 001, `arcod run --down` | fixed (проверено 19.11, c72e338) | 19.11.2026 |
| [#3](https://github.com/chubakur/arcod/issues/3) | В `examples` нет литерала списка: `W012` не закрыть для `list<T>` | 001, `arcod check` | fixed (проверено 19.11, c72e338) | 19.11.2026 |
| [#4](https://github.com/chubakur/arcod/issues/4) | У подкоманд нет `--help`, неизвестный флаг даёт стектрейс | 001, `arcod run --help` | fixed | 18.11.2026 |
| [#5](https://github.com/chubakur/arcod/issues/5) | Два capability с одним `redis(host)` дают дубликат сервиса в compose | 002, `arcod build --impl` + `docker compose config` | fixed | 18.11.2026 |
| [#6](https://github.com/chubakur/arcod/issues/6) | impl: sandbox запрещает документированный `io.fetch` | 002, `arcod build --impl` | fixed | 18.11.2026 |
| [#7](https://github.com/chubakur/arcod/issues/7) | queue: `io.queueDead()` с redis падает на RESP-массиве | 002, `GET /v1/dead` | fixed | 18.11.2026 |
| [#8](https://github.com/chubakur/arcod/issues/8) | queue: job с одним параметром получает весь объект сообщения | 002, публикация `{eventId}` | fixed | 18.11.2026 |
| [#9](https://github.com/chubakur/arcod/issues/9) | sql: `io.find` падает с `TypeError: q is not a function` | 003, `store: sql` + список | fixed | 19.11.2026 |
| [#10](https://github.com/chubakur/arcod/issues/10) | kv: нет CAS/атомарного счётчика для read-modify-write | 003, параллельные `POST /ops`; 010, остаток `sql`-товара | fixed (проверено 30.11, d0af3fc: 10 параллельных `updateWhere {inc:1}` → seq 10) | 30.11.2026 |
| [#11](https://github.com/chubakur/arcod/issues/11) | impl: тела операций делят один модуль, top-level имена сталкиваются в рантайме | 004, `const LINES` в `tick` и `replay` | fixed | 19.11.2026 |
| [#12](https://github.com/chubakur/arcod/issues/12) | timers: нет отложенного запуска at/after, дедлайн нельзя закрыть без запроса | 004, `settle` на каждом `tick` | fixed (закрыто решением владельца: `queuePublishLater`; проверено 30.11, d0af3fc) | 30.11.2026 |
| [#13](https://github.com/chubakur/arcod/issues/13) | rules: `unique` не поддерживает составной ключ — модель хранит синтетическое поле | 005, `arcod check` на `unique F.(name, fence)` | fixed | 19.11.2026 |
| [#14](https://github.com/chubakur/arcod/issues/14) | http: ошибка не может вернуть данные — в 409 нет fence и `expiresAt` | 005, `POST /v1/locks/:name/acquire` | fixed | 19.11.2026 |
| [#15](https://github.com/chubakur/arcod/issues/15) | store: нет count/агрегата — счётчики индекса считаются полным сканом | 006, `GET /v1/stats` | fixed (проверено 20.11, 59ed63e) | 20.11.2026 |
| [#16](https://github.com/chubakur/arcod/issues/16) | examples: элемент списка не читается — `hits[0]` даёт `unsupported call expression` | 006, `arcod test --impl` | fixed (проверено 20.11, 59ed63e) | 20.11.2026 |
| [#17](https://github.com/chubakur/arcod/issues/17) | test: второй path-параметр сдвигает аргументы тела — примеры получают чужие значения | 007, `arcod test --impl` на route с двумя `:param` | fixed (проверено 20.11, 59ed63e) | 20.11.2026 |
| [#18](https://github.com/chubakur/arcod/issues/18) | llm: нет `embed` — векторному хранилищу нечем считать эмбеддинги | 007, `text`-запрос без llm | fixed (проверено 20.11, 59ed63e) | 20.11.2026 |
| [#19](https://github.com/chubakur/arcod/issues/19) | store: `insert` без `id` даёт 400 `Invalid` без указания поля, `check` молчит | 007, коллекция с натуральным ключом; подтверждено на 008 (`Claim`) | fixed (проверено 20.11, 59ed63e) | 20.11.2026 |
| [#20](https://github.com/chubakur/arcod/issues/20) | store: `find` умеет только равенство — таймеры и очереди сканируют всю сущность | 008, выбор должных запусков по `nextAt` | fixed (проверено 20.11, 59ed63e) | 20.11.2026 |
| [#21](https://github.com/chubakur/arcod/issues/21) | impl: неизвестное имя сущности в `io.*` даёт 500 `Internal` без имени и стектрейса | 008, `'Workflow'` вместо `WorkflowRec` | fixed (проверено 20.11, 59ed63e) | 20.11.2026 |
| [#22](https://github.com/chubakur/arcod/issues/22) | sql: `io.find` падает — `const q` перекрывает `q(name)` в `entityFind` | 009, `GET /v1/reports` (list); 010, `io.find('Product')` | fixed (проверено 20.11, 59ed63e) | 20.11.2026 |
| [#23](https://github.com/chubakur/arcod/issues/23) | sandbox: `io.fetch(...)` ловится как raw network | 009, `arcod build --impl` | fixed (проверено 20.11, 59ed63e) | 20.11.2026 |
| [#24](https://github.com/chubakur/arcod/issues/24) | sql: `bind store -> postgres` генерирует MySQL-клиент, `/healthz` зависает | 009, bind postgres | fixed (проверено 20.11, 59ed63e) | 20.11.2026 |
| [#26](https://github.com/chubakur/arcod/issues/26) | olap: `uses x: olap` + `x.insert` проходят check, clickhouse поднимается, но эффектов и адаптера нет | 011, `main.arc` без olap; минимальный спек в issue | fixed (проверено 20.11, 59ed63e) | 20.11.2026 |
| [#27](https://github.com/chubakur/arcod/issues/27) | emit: DTO-типы становятся таблицами; `id: string` в ответе даёт `PRIMARY KEY (TEXT)` и MySQL 1170 | 011, `AlertAck { id: string }` → миграция alertack | fixed (проверено 20.11, 59ed63e) | 20.11.2026 |
| [#28](https://github.com/chubakur/arcod/issues/28) | jobs: тело с одним параметром получает `{param}`, пример 009 ждёт значение — задание теряется молча | 011, `rollup` без защитного разбора; 009 `process` | fixed (проверено 20.11, 59ed63e) | 20.11.2026 |
| [#25](https://github.com/chubakur/arcod/issues/25) | `build --impl` не пересобирает docker-образ: `compose up` поднимает старый impl | 010, правка `impl` + `compose up` | fixed (проверено 20.11, 59ed63e) | 20.11.2026 |
| [#29](https://github.com/chubakur/arcod/issues/29) | postgres: SCRAM client-first без gs2-заголовка `n,,` — сервис не аутентифицируется | 012, `bind store -> postgres` | fixed (проверено 24.11, 4f206dd; SCRAM ок, postgres+queue блокирует #43) | 24.11.2026 |
| [#30](https://github.com/chubakur/arcod/issues/30) | queue: `bind events -> rabbitmq` поднимает брокер, но рантайм его игнорирует | 012, 009 | fixed | 23.11.2026 |
| [#31](https://github.com/chubakur/arcod/issues/31) | sql: `list<string>` в сущности не вставляется в MySQL JSON (3144) | 012, Tech.skills | fixed | 23.11.2026 |
| [#32](https://github.com/chubakur/arcod/issues/32) | docs: `io.remote` возвращает {status, body}, README показывает тело | 012, Router.offer | fixed | 23.11.2026 |
| [#33](https://github.com/chubakur/arcod/issues/33) | mail: провайдер mailpit объявлен, но у capability нет эффектов | 012 | fixed | 23.11.2026 |
| [#46](https://github.com/chubakur/arcod/issues/46) | job: нет отменяемого контекста — выполняющийся внешний вызов не прервать | 037, cancel посреди slow-шага | fixed (проверено 30.11, d0af3fc: `cancelJob` + `io.signal` → phase cancelled) | 30.11.2026 |
| [#47](https://github.com/chubakur/arcod/issues/47) | contract: POST всегда 201, нельзя объявить 200 для идемпотентного действия | 037, `POST /v1/runs/:id/cancel` → 201 | fixed (проверено 24.11, 6b5e477) | 25.11.2026 |
| [#34](https://github.com/chubakur/arcod/issues/34) | store: нет агрегата (sum/avg) — деньги в отчёте считаются вычиткой строк и молча занижаются | 013, `impl/stats.mjs` | fixed (проверено 24.11, 411c01d) | 24.11.2026 |
| [#36](https://github.com/chubakur/arcod/issues/36) | sql: параллельные io-вызовы на одном MySQL-соединении обмениваются наборами строк | 014, job transcode + HTTP | fixed (проверено 24.11, 411c01d) | 24.11.2026 |
| [#37](https://github.com/chubakur/arcod/issues/37) | kv: `bind cache -> redis` поднимает контейнер, но io.save/load пишут в SQL `arcod_kv` | 014, первая версия | fixed (проверено 24.11, 411c01d) | 24.11.2026 |
| [#38](https://github.com/chubakur/arcod/issues/38) | impl: операция `request` роняет сервис — `Identifier 'handleRequest' has already been declared` | 015, операция `request` | fixed (проверено 24.11, 411c01d) | 24.11.2026 |
| [#39](https://github.com/chubakur/arcod/issues/39) | impl: файлы склеиваются в один модуль — одинаковое имя функции ломает `build --impl` | 015, `subjectHash` в двух файлах | fixed (проверено 24.11, 411c01d) | 24.11.2026 |
| [#40](https://github.com/chubakur/arcod/issues/40) | Нет способа вызвать операцию по расписанию: cron есть только у workflow | 016, операция `closeDue` | closed как duplicate → #12 | 24.11.2026 |
| [#41](https://github.com/chubakur/arcod/issues/41) | Несколько `service` в одном модуле: `check` чист, но в compose и роутинге только первый | тест Store + Cache | fixed (проверено 27.11, 8216371) | 27.11.2026 |
| [#42](https://github.com/chubakur/arcod/issues/42) | endpoint: `localhost` → `host.docker.internal`, fetch выбирает IPv6 и падает | 016, `io.remote` Mailer | fixed (проверено 25.11, 0a77141) | 25.11.2026 |
| [#43](https://github.com/chubakur/arcod/issues/43) | postgres + queue: outbox-DDL с запятой перед `)` — миграции падают | 036, минимальный pgprobe2 | fixed (проверено 24.11, 9233d2d) | 24.11.2026 |
| [#48](https://github.com/chubakur/arcod/issues/48) | blob: `io.blobPut` принимает только string — бинарные вложения хранятся base64 | 038, вложение письма в S3 | fixed (проверено 30.11, d0af3fc: `blobPutBytes/GetBytes`, 054 этикетка) | 30.11.2026 |
| [#49](https://github.com/chubakur/arcod/issues/49) | queue: dead letter только читается — запись нельзя снять после replay | 038, `replay` + `GET /v1/dead` | fixed (проверено 24.11, 6b5e477) | 25.11.2026 |

| [#44](https://github.com/chubakur/arcod/issues/44) | hash: `bind sig -> local` проходит check, но `io.hash` в рантайме нет — 500 | 017, первая версия спеки с `sig: hash` | fixed (проверено 25.11, 0a77141) | 25.11.2026 |
| [#52](https://github.com/chubakur/arcod/issues/52) | impl: kv-алиас (`cache.get/set`) не описан — `io.load/io.save` ждут конверт `{b,h}` и пишут под `msg:` | 040, `impl/online.mjs` | fixed (проверено 30.11, d0af3fc; 054 relayScan `io.set` → `io.get`) | 30.11.2026 |
| [#53](https://github.com/chubakur/arcod/issues/53) | contract: ответ файлом — op с `blob.get` отдаёт JSON-запись с `content`, не байты с content-type | 040, `op exportFile` | fixed (проверено 30.11, d0af3fc; 054 `file: text/plain`, content-disposition) | 30.11.2026 |
| [#54](https://github.com/chubakur/arcod/issues/54) | sql: duplicate insert (unique violation) вешает сервис — нет 409, `/healthz` не отвечает | 041, второй `POST /v1/zones` с тем же именем | fixed (проверено 26.11, bbd0a2b) | 26.11.2026 |
| [#55](https://github.com/chubakur/arcod/issues/55) | job: упавший консьюмер исчезает молча — ошибка только в dead-letter очереди | 042, job с `throw` + `io.queuePublish` | fixed (проверено 27.11, 8216371) | 27.11.2026 |
| [#56](https://github.com/chubakur/arcod/issues/56) | contract: идемпотентный повтор POST не может ответить 200 — статус всегда объявленный 201 | 042, повтор `POST /v1/events` с тем же `clientEventId` | fixed (проверено 30.11, d0af3fc; 054 201→200) | 30.11.2026 |
| [#57](https://github.com/chubakur/arcod/issues/57) | Параллельные op с `events.publish`: конфликт в одном откатывает другой и отдаёт 500 (`25P02`) вместо 409 | минимальный спек `Rows.put` + два параллельных POST с одним id; 043, гонка append | fixed (проверено 27.11, 5e12c16) | 27.11.2026 |
| [#58](https://github.com/chubakur/arcod/issues/58) | sql: `update` без предусловия — параллельные записи теряют обновления (нет CAS) | 044, 10 параллельных `POST /v1/docs/:id/ops` с разными `clientId`: все 201, version 2 вместо 10 | fixed (проверено 30.11, d0af3fc: version 10, все 10 символов) | 30.11.2026 |
| [#61](https://github.com/chubakur/arcod/issues/61) | impl: `events.dead` вызывается как `io.queueDead`, `io.dead` отсутствует — 500 на `GET /v1/dead` | 046, `io.dead('matchmake')` → `TypeError` | fixed (проверено 30.11, d0af3fc; 054 `GET /v1/dead` → 200 `[]`) | 30.11.2026 |
| [#63](https://github.com/chubakur/arcod/issues/63) | check: kv-алиас нельзя связать с сервисом на `sql` (A094) — SQL-сервису недоступен TTL-кэш/дедуп | 047, `uses seen: kv(ttl: 900s)` рядом с `uses store: sql` → A094 | fixed (проверено 30.11, d0af3fc; 054 sql + live kv) | 30.11.2026 |
| [#64](https://github.com/chubakur/arcod/issues/64) | identity: `auth op` без объявленного `error Unauthorized` проходит check, но анонимный запрос — 500 вместо 401 | 048, `auth op myTenants` без `errors: Unauthorized` → анонимный `GET /v1/tenants` = 500 | fixed (проверено 30.11, d0af3fc: аноним 401 `Unauthorized`) | 30.11.2026 |
| [#65](https://github.com/chubakur/arcod/issues/65) | llm: `io.chat` не возвращает `usage` — бюджет агента считается по длине строк | 050, `impl/execute.mjs` | fixed (проверено 30.11, d0af3fc: usage 11/7/18) | 30.11.2026 |
| [#66](https://github.com/chubakur/arcod/issues/66) | llm: нет `tools`/`tool_calls` — агенту приходится парсить JSON из текста | 050, `impl/execute.mjs` | fixed (проверено 30.11, d0af3fc: toolCalls lookup + args) | 30.11.2026 |
| [#67](https://github.com/chubakur/arcod/issues/67) | openai(baseUrl:): localhost не переписывается на host.docker.internal, в отличие от endpoint (#42) | 050, `bind model` | fixed (проверено 30.11, d0af3fc: LLM_BASE_URL + extra_hosts) | 30.11.2026 |
| [#59](https://github.com/chubakur/arcod/issues/59) | job: консьюмер с параметром, вернувший `undefined`, ретраится и уходит в dead-letter | 045, bare job | fixed (проверено 30.11, d0af3fc: bare-job acked, dead 0) | 30.11.2026 |
| [#60](https://github.com/chubakur/arcod/issues/60) | impl: нет исходящего HTTP — почту и внешний API из op/job не вызвать | 045/047, письма и PagerDuty | fixed (проверено 30.11, d0af3fc: mail + endpoint `io.remote`) | 30.11.2026 |
| [#69](https://github.com/chubakur/arcod/issues/69) | check: A106 срабатывает на корректно вложенное `impl/<service>/<op>` в мультиязычном модуле | 054, `attempt-multilingual` | fixed (проверено 01.12, f72aeb3: 054 `check` 0 ошибок) | 01.12.2026 |
| [#70](https://github.com/chubakur/arcod/issues/70) | check: A097 считает поле записи `status: "<домен>"` исходом HTTP-операции | 055, `impl/Api/createSample.mjs` | fixed (проверено 01.12, f72aeb3: 055 `check` 0 ошибок; рантайм — #84) | 01.12.2026 |
| [#71](https://github.com/chubakur/arcod/issues/71) | python: сервис не может владеть job-консьюмером — очередь только публикуется | 055, `Billing` | fixed (проверено 01.12, f72aeb3: 061 Python `auditAccepted` считает) | 01.12.2026 |
| [#72](https://github.com/chubakur/arcod/issues/72) | olap: `datetime` в `where` уходит как ISO с T/Z, ClickHouse отвергает параметр `DateTime64` | 056, `usageSummary`/`settlePeriod` | fixed (закрыт; не перепроверен — 056 блокирован #82) | 30.11.2026 |
| [#73](https://github.com/chubakur/arcod/issues/73) | olap: `run` не применяет `clickhouse/schema.sql`, compose не публикует 8123 для `migrate` | 056, `smoke.sh` | fixed (закрыт; не перепроверен — 056 блокирован #82) | 30.11.2026 |
| [#74](https://github.com/chubakur/arcod/issues/74) | impl: top-level имя тела совпадает с внутренним именем рантайма — сервис падает на старте | 056, `const METRICS` | fixed (проверено 01.12, f72aeb3: 056 стартует; падение позже — #82) | 01.12.2026 |
| [#75](https://github.com/chubakur/arcod/issues/75) | build: сервису без sql достаётся весь SQL-чейнджлог в `migrations-service-<name>` | 057, `migrations-service-settlement`; 058, `migrations-service-segmenter` | fixed (проверено 01.12, f72aeb3: в 057 таких сервисов нет) | 01.12.2026 |
| [#76](https://github.com/chubakur/arcod/issues/76) | go: job-консьюмер не читает blob/sql — импорт несёт весь CSV через очередь | 076, Go `screen` читает квитанцию из S3 | fixed (проверено 07.12, 2c710c0: один ключ, без `objects/`) | 07.12.2026 |
| [#77](https://github.com/chubakur/arcod/issues/77) | check: A003 срабатывает на слово «Redis» в комментарии внутри `service` | 059, комментарий в блоке `Api` | fixed (проверено 01.12, f72aeb3: 059 `check` 0 ошибок) | 01.12.2026 |
| [#78](https://github.com/chubakur/arcod/issues/78) | check: одно имя операции в двух `service` — тело приписывается чужому рантайму (A027/A105) | 059, `Api.stats` + `Progress.stats` | fixed (проверено 01.12, f72aeb3: 059 `check` 0 ошибок) | 01.12.2026 |
| [#79](https://github.com/chubakur/arcod/issues/79) | sql: `io.incr` на postgres падает `q is not defined` — счётчик не двигается | 060, компенсация `dropFlight` | fixed (закрыт; не перепроверен) | 30.11.2026 |
| [#80](https://github.com/chubakur/arcod/issues/80) | saga: у job с `saga:` нет тела и нет наблюдаемого исхода — «провал» пишут шаги вручную | 060, отель 503 / отказ карты | fixed (проверено 01.12, `8cbaccb`) | 01.12.2026 |
| [#81](https://github.com/chubakur/arcod/issues/81) | check: `file:` не принимает media type с параметрами (`text/plain; charset=utf-8`) | 060, `voucher` | fixed (проверено 01.12, f72aeb3: 060 + charset, 0 ошибок) | 01.12.2026 |
| [#82](https://github.com/chubakur/arcod/issues/82) | impl: Node job-консьюмеры и шаги саги не подключаются при ключах тел `<service>/<op>` | 056, `startConsumers() {}`; 061, `OWN_OPS` пуст | fixed (проверено 01.12, `8cbaccb`) | 01.12.2026 |
| [#83](https://github.com/chubakur/arcod/issues/83) | http: значения по умолчанию у параметров не применяются — параметр с default обязателен | 060 `createOffer(currency = "EUR")`; 061 `createCompany` | fixed (проверено 01.12, `8cbaccb`) | 01.12.2026 |
| [#84](https://github.com/chubakur/arcod/issues/84) | runtime: поле записи `status` считается исходом HTTP-операции даже при чистом `check` | 061, `createBatch` с `status: "rejected"` → 500 | fixed (проверено 01.12, `8cbaccb`) | 01.12.2026 |
| [#85](https://github.com/chubakur/arcod/issues/85) | go: одно тело — один файл операции; второй op даёт duplicate stub, W050 собирает 501 | 061, `validate.go` + `opArchive`; `validateBatch.go` → 501 | fixed (проверено 01.12, `8cbaccb`) | 01.12.2026 |
| [#86](https://github.com/chubakur/arcod/issues/86) | external service: `io.remote` бросает исключение на 4xx — тело ошибки внешнего сервиса нельзя отобразить в объявленный error | 062, `impl/Api/createRun.mjs` + `remoteCall` в сборке | fixed (проверено 01.12, `30d128e`: 400 с JSON → `{status, body}`) | 01.12.2026 |
| [#87](https://github.com/chubakur/arcod/issues/87) | kv: Node-алиас пишет под `msg:` и в конверте, Go-кит читает сырой ключ — один Redis, два пространства имён | 063, `io.set('limit:…')` + Go `io.KV.Get`; `io.get('usage:…')` → null | fixed (проверено 01.12, `30d128e`: node set → go get, go incr → node counter) | 01.12.2026 |
| [#88](https://github.com/chubakur/arcod/issues/88) | python: в ките нет blob — Python-джоб не может прочитать объект S3, только сообщение очереди | 064, `Normalizer` на `uses files: blob` → A115 | fixed (проверено 03.12, 3ece3a6: Python blobGet в джобе читает объект Node) | 03.12.2026 |

| [#89](https://github.com/chubakur/arcod/issues/89) | postgres: два сервиса применяют один changelog одновременно — `CREATE TABLE IF NOT EXISTS` гоняется, второй падает | 065, первый Auditor на SQL; `compose up` | fixed (проверено 03.12, 3ece3a6: два SQL-сервиса, оба healthz 200) | 03.12.2026 |
| [#90](https://github.com/chubakur/arcod/issues/90) | go: `KV.Get` не читает счётчик, записанный `KV.Incr` (сырой ключ vs `msg:`) | 065, `GET /v1/stats/:id` | fixed (проверено 03.12, 3ece3a6: Incr -> GetRaw 1, 2) | 03.12.2026 |
| [#91](https://github.com/chubakur/arcod/issues/91) | python: тело не может импортировать stdlib (`hashlib`) — аудит требует ручного SHA-256 | 065, `impl/Auditor/record.py` | fixed (проверено 03.12, 3ece3a6: import hashlib в теле, hex совпал) | 03.12.2026 |
| [#92](https://github.com/chubakur/arcod/issues/92) | python: `sql + kv` в одном сервисе запрещён (A115), Node после #63 умеет | 065, Auditor на SQL + counters kv | fixed (проверено 07.12, 2c710c0: A115 снят, `io.sql.*` + `io.kv.*`, без пространства имён — A135; runtime SQL блокирует #110) | 07.12.2026 |
| [#93](https://github.com/chubakur/arcod/issues/93) | blob: Node пишет `objects/<key>`, Go читает `<key>` — межъязыковой адрес объекта | 068, Go `BlobGet` манифестов и `BlobPut` патча | fixed (проверено 03.12, 3ece3a6: Node put -> Go get, 16 байт) | 03.12.2026 |
| [#94](https://github.com/chubakur/arcod/issues/94) | `io.actor()` без email: письмо автору требует адрес из тела запроса | 068, `createRepo` → `ownerEmail` | fixed (проверено 07.12, 2c710c0: 076, письмо на ann@example.com из actor.email) | 07.12.2026 |
| [#95](https://github.com/chubakur/arcod/issues/95) | python: публикация в очередь — `io.publish`, у Node/Go — `queuePublish`; `check` молчит, сообщение уходит в dead letter | 068, `impl/Reviewer/review.py` | fixed (проверено 03.12, 3ece3a6: queuePublish = publish, джоб опубликовал) | 03.12.2026 |

| [#96](https://github.com/chubakur/arcod/issues/96) | Kit parity: Go и Python должны говорить тот же контракт, что Node | 076, три рантайма на одном модуле | fixed (проверено 07.12, 2c710c0: blob/queue/kv; Go sql — только kv-фасад) | 07.12.2026 |
| [#97](https://github.com/chubakur/arcod/issues/97) | blob: list(prefix), stat(key) и подписанная ссылка для прямой загрузки | 071, tree + smoke | fixed (проверено 03.12, 3ece3a6) | 03.12.2026 |
| [#98](https://github.com/chubakur/arcod/issues/98) | store: явная транзакция на несколько сущностей | 070, инцидент + таймлайн; 073, два insert + дубликат | fixed (проверено 04.12, ff1f5f0: 409, counts 0/0) | 04.12.2026 |
| [#99](https://github.com/chubakur/arcod/issues/99) | http: операция не читает заголовки, query и метод запроса | 076, `ANY /v1/echo/*` | fixed (проверено 07.12, 2c710c0: method/path/suffix/query/header) | 07.12.2026 |
| [#100](https://github.com/chubakur/arcod/issues/100) | hash: digest(algo, text) для контентных хешей, не только паролей | 071, reset-токены и хеш-цепочка | fixed (проверено 03.12, 3ece3a6) | 03.12.2026 |
| [#101](https://github.com/chubakur/arcod/issues/101) | hash: digest(algo, text) — дубль #100 | 071 | fixed, дубль #100 | 03.12.2026 |
| [#102](https://github.com/chubakur/arcod/issues/102) | reuse: use module обещает импорт, но ничего не импортирует | 071, минимальный спек | fixed (проверено 03.12, 3ece3a6) | 03.12.2026 |
| [#103](https://github.com/chubakur/arcod/issues/103) | node: io.counter падает store.incrby is not a function, когда рядом sql и kv | 071, login считал неудачи через cache.counter; 073, просмотры | fixed (проверено 04.12, ff1f5f0: n=1,2) | 04.12.2026 |
| [#104](https://github.com/chubakur/arcod/issues/104) | http: своя ошибка всегда 500 — нельзя объявить 4xx для доменного кода | 071, error InvalidCredentials -> 500; 073, SkuTaken 409 | fixed (проверено 04.12, ff1f5f0: 401 и 409) | 04.12.2026 |
| [#105](https://github.com/chubakur/arcod/issues/105) | stream: websocket-топик без личности — аноним читает приватную комнату | 076, `/ws?topic=account:<id>` + `canJoin` | fixed (проверено 07.12, 2c710c0: 401/403/101 с Authorization; `?token=` — #114) | 07.12.2026 |
| [#106](https://github.com/chubakur/arcod/issues/106) | auth: обязательные параметры проверяются до аутентификации — аноним получает 400 и схему | 076, `POST /v1/accounts` с `{}` | fixed (проверено 07.12, 2c710c0: 401) | 07.12.2026 |
| [#107](https://github.com/chubakur/arcod/issues/107) | check: A126 не видит записи, разрешённые в service effects | 076, `topUp` без `effects:` на операции | fixed (проверено 07.12, 2c710c0: 0 ошибок) | 07.12.2026 |
| [#108](https://github.com/chubakur/arcod/issues/108) | kv: атомарный claim (SET NX) есть в рантайме, но не в capability — дедуп гоняется между репликами | 076, два `topUp` с одним ключом | fixed (проверено 07.12, 2c710c0: баланс +10000 один раз) | 07.12.2026 |
| [#109](https://github.com/chubakur/arcod/issues/109) | olap: `append` принимает одну строку — пачка из 200 событий это 200 HTTP-запросов | 076, `loadAnalytics` | **regressed**, переоткрыт: `io.olapAppendMany` есть в рантайме, но не в `makeIo` | 07.12.2026 |
| [#110](https://github.com/chubakur/arcod/issues/110) | python: sql-сервис тащит DTO-таблицы в MIGRATIONS — второй SQL-сервис падает на общем `arcod_migrations` | 076, `Books` на sql до обхода | **regressed**, переоткрыт: `accountack` в `MIGRATIONS` | 07.12.2026 |
| [#111](https://github.com/chubakur/arcod/issues/111) | check: W048 срабатывает на `io.remote` внутри `try/catch`, хотя подсказка предлагает именно catch | 076, `quote` + FX 503 | fixed (проверено 07.12, 2c710c0: W048 нет, fallback 200) | 07.12.2026 |
| [#112](https://github.com/chubakur/arcod/issues/112) | go: тело не может использовать `regexp` — content guard ищет секреты вручную | 075, `impl/Guard/scan.go` | fixed (проверено 07.12, 2c710c0: `regexp` в allowlist) | 07.12.2026 |
| [#113](https://github.com/chubakur/arcod/issues/113) | python: тело не может импортировать `csv` — выписка собирается вручную | 076, `impl/Books/statement.py` | open | 07.12.2026 |
| [#114](https://github.com/chubakur/arcod/issues/114) | stream: `?token=` проверяет JWT, но `canJoin` видит `io.actor() === null` — владельцу 403 | 076, `/ws?topic=account:<id>&token=…` | open | 07.12.2026 |
| [#115](https://github.com/chubakur/arcod/issues/115) | http: тело-`bytes` больше 64 КиБ отбивается 400, если операция не называется `create`; объявленный `max` игнорируется | 078, `createSnapshot` с `max: 1mb`, тело 176 КБ | open | 07.12.2026 |
| [#116](https://github.com/chubakur/arcod/issues/116) | hash: Node `io.digest` приводит Buffer к строке — sha256 бинарных байтов неверен | 078, `restoreObject` → `io.digest` | open | 07.12.2026 |
| [#117](https://github.com/chubakur/arcod/issues/117) | go: Go-кит уже, чем Node — SQL/OLAP/mail недоступны, «Go — единственный писатель таблицы» не собрать | 078; 079, Planner/Collector не пишут `ScheduleRun` | open | 07.12.2026 |
| [#119](https://github.com/chubakur/arcod/issues/119) | blob: нет потокового чтения/записи — большой объект S3 читается и пишется целиком | 079, `Analyst.report`, `createSchedule` | open | 07.12.2026 |
| [#120](https://github.com/chubakur/arcod/issues/120) | lifecycle: нет `onStart`/повторяющегося job — самопубликующийся тик-цикл не переживает потерю цепочки | 079, `Api.tick`/`createSchedule` | open | 07.12.2026 |
| [#121](https://github.com/chubakur/arcod/issues/121) | saga: шаг саги — только HTTP-операция, `internal op` нет | 060, шаги `holdFlight`/`bookHotel`/`charge` | open | 07.12.2026 |
| [#122](https://github.com/chubakur/arcod/issues/122) | go: в allowlist нет `crypto/subtle` — HMAC сравнивается через `==` | 071, `impl/Signer/*` | open | 07.12.2026 |
| [#123](https://github.com/chubakur/arcod/issues/123) | kv: `io.counter` без TTL — счётчик не годится в dedupe-маркер | 074, `seen:*` | open | 07.12.2026 |
| [#124](https://github.com/chubakur/arcod/issues/124) | vector: нет ANN/vector-провайдера — поиск идёт полным сканом | 075, `search` | fixed (проверено 09.12, f775e79: pgvector + `uses index: vector(dim:)`) | 09.12.2026 |
| [#125](https://github.com/chubakur/arcod/issues/125) | geo: нет `geometry`/пространственных предикатов — point-in-polygon вручную | 041, `impl/quote.mjs` | open | 07.12.2026 |
| [#126](https://github.com/chubakur/arcod/issues/126) | module: нет поддерживаемой композиции нескольких модулей — mixed `check` и общие миграции | 055, три рантайма в одном модуле | open | 07.12.2026 |
| [#118](https://github.com/chubakur/arcod/issues/118) | olap: у `append` нет ключа идемпотентности — rollup через Postgres+ClickHouse нельзя повторить ровно один раз | 077, `loadOee`: append → update флага | open | 07.12.2026 |
| [#131](https://github.com/chubakur/arcod/issues/131) | compose: endpoint URL есть только у front-сервиса — Go/Python-консьюмер не может вызвать внешний сервис | 083, Go `io.Call` / Python `io.remote` → `INSURER_URL is empty` | fixed (проверено 09.12, f775e79) | 09.12.2026 |
| [#132](https://github.com/chubakur/arcod/issues/132) | check: Node `io.publish` (stream) и `io.queuePublish` (queue) молча взаимозаменяемы | 083, `claim_requested` через `io.publish` → job не стартовал | fixed (проверено 09.12, f775e79: W056) | 09.12.2026 |
| [#133](https://github.com/chubakur/arcod/issues/133) | check: A141 блокирует сборку модуля, чей второй sql-сервис уже работал (082) | 082, `check` → 5 A141 | open | 09.12.2026 |
| [#134](https://github.com/chubakur/arcod/issues/134) | http: `bytes`-параметр это base64-текст, `max` считает закодированную длину | 084, `uploadEvidence` 2mb | open | 09.12.2026 |
| [#135](https://github.com/chubakur/arcod/issues/135) | kv: `io.claim` пишет raw-ключ, `io.del` — `msg:`; claim нельзя отпустить, отказ держит станцию весь TTL | 085, denied start → valid start = 409 | open | 09.12.2026 |
| [#136](https://github.com/chubakur/arcod/issues/136) | docs: Go `io.QueuePublish` показан как statement, но возвращает `(id, error)` — сборка падает | 085, `build --impl` | open | 09.12.2026 |

## Перепроверка 01.12.2026 (перед 061 и 063)

Закрыты после прошлой проверки: #69–#78, #79, #81 (30.11, 13:46–19:07 UTC).
Чистый worktree `origin/main` = `f72aeb3`; контейнеры и `.arcod` удалены,
сборка через `node /tmp/arcod-verify/bin/arcod.mjs`.

Вторая проверка, тот же день: worktree `origin/main` = `8cbaccb`.

* #80, #82, #83, #84, #85 — **не воспроизводятся**, статус `fixed`.
  #82: 056 `smoke.sh` → PASS (clickhouse 3 строки, settle, charge после 503),
  `CONSUMERS` не пуст; сага `examples/saga` выполняет и компенсирует свой шаг.
  #83: минимальный спек с `region = "eu"` — default применяется, явное значение
  выигрывает. #84: запись с `status: "rejected"` → 201. #85: два тела в одном
  `.go` не дублируются, op без тела роняет `build --impl` с именем функции.
* #69, #70, #74, #75, #77, #78, #81 — **не воспроизводятся**, статус `fixed`.
  Проверены `check`/сборкой/стартом на 054, 055, 056, 057, 059 и на копии 060
  с `file: "text/plain; charset=utf-8"`; комментарии с выводом в issue.
* #71 — **fixed**: Python-сервис `TaxDesk` в 061 владеет консьюмером
  `auditAccepted`; smoke PASS, `GET /v1/audit` → `{batches:1, vatCents:6650}`.
* #76 — **regressed, переоткрыт**: Node пишет ключ с префиксом `objects/`,
  Go `BlobGet` читает без него; в moto лежит `objects/batches/<id>.json`, а
  Go-валидатор получает «batch object not found». Обход в 061 — `objects/ + key`.
* #72, #73 — закрыты, но **не перепроверены**: 056-smoke не доходит до
  ClickHouse, потому что Node-консьюмеры не стартуют (#82).
* #79 — закрыт, **не перепроверен** (для чистого теста нужен отдельный
  postgres-спек; 060 зависит от #82).

061-tax-invoice-clearing — PASS: 3 рантайма (node+go+python), 6 внешних систем
(postgres, redis, s3, keycloak, mailpit, мок налогового шлюза), 2 фоновых
консьюмера (Go archive, Python audit). `check` 0 ошибок. Из-за #82
регистрация пакета синхронная; из-за #76 Go читает `objects/`-ключ; поле
`status` переименовано в `phase` из-за #84. Новые #82–#85.

## Перепроверка 01.12.2026 (перед 062)

Закрытых после проверки перед 061 нет: все CLOSED имеют closedAt не позже
30.11 (последние — #69–#81), они уже проверены на `f72aeb3`. #76 остаётся
переоткрытым. Чистый worktree не поднимался — перепроверять нечего.

062-payroll-run — PASS: 3 рантайма (node+go+python), 6 внешних систем
(postgres, redis, s3, keycloak, mailpit, мок банка), 2 консьюмера
(Go reconcile, Python audit). `check` 0 ошибок, smoke PASS.
Новый #86 (io.remote бросает на 4xx). Комментарии: #82 (Node-консьюмер не подключается — оба
консьюмера вынесены), #85 (две Go-операции → IBAN-проверка продублирована).
Обходы: #83 (без default-параметров), #84 (phase вместо status), #76 (Go не
трогает S3), #80 (идемпотентность банка вместо хука саги).

## Перепроверка 30.11.2026 (перед 060)

Новых закрытых после проверки перед 059 нет: последнее закрытие — #56
(27.11, 22:07 UTC), оно уже перепроверено на `d0af3fc` и стоит `fixed`.
Чистый worktree не поднимался — переоткрывать нечего. arcod обновлён до
`15bc030` (terraform AWS, `store.incr`, olap-datetime, ini-схема ClickHouse).

060-trip-orchestrator — PASS: три рантайма (node + go + python), 6 внешних
систем (postgres, redis, s3, keycloak, mailpit, мок авиакомпании/отеля/карты),
сага из 4 шагов с 4 компенсациями и два консьюмера. `check` 0 ошибок.
Новые пробелы: #79 (`io.incr` на postgres — `q is not defined`; обошли
`updateWhere { inc }`), #80 (нет хука терминального исхода саги), #81 (`file:`
отвергает `text/plain; charset=utf-8`). Комментарии: #69 (W050/W011 на Go при
рабочем консьюмере), #70 (A097 на `where.status` не воспроизводится), #78
(`Trips.quote` → A105 у `Pricing`; переименовали в `priceTrip`).

## Перепроверка 30.11.2026 (перед 059)

Новых закрытых после предыдущей записи нет: `closedAt` всех закрытых — не позже
27.11, а комментарии «проверено 30.11» относятся к уже записанным #10, #12,
#46, #48, #52, #53, #56, #58–#61, #63–#67. Чистый worktree не поднимался.

059 — PASS: 3 рантайма (node+go+python), 6 внешних систем, 3 консьюмера.
Новые пробелы: #77 (A003 на комментарий внутри service) и #78 (одно имя
операции в двух service). Дополнены #70 (A097 на `where.status`) и #75
(чейнджлог у Go-сервиса без sql).

## Перепроверка 30.11.2026 (перед 057)

Закрытых **после** прошлой проверки нет: всё, что закрыто 30.11 (06:57–08:42),
уже перепроверено на чистом состоянии (`d0af3fc`) в прогоне 056 и записано
выше (#10, #12, #46, #48, #52, #53, #56, #58, #59–#61, #63–#67). #69–#74
остались открытыми. Чистый worktree не поднимался — перепроверять нечего.

Новые пробелы из 057: #75 (лишние SQL-миграции у Go-сервиса без sql);
добавлены комментарии в #69 (W050 и на Go-job-теле) и #70 (литерал `status`
в `where` у `updateWhere`). Пример 057 — PASS, 6 внешних систем,
три рантайма.

## Перепроверка 19.11.2026 (перед 006)

Закрыты после прошлой проверки: #11, #13, #14 (18.11.2026, 16:34–16:44).
Все три проверены на чистом состоянии (19.11.2026, `c72e338`): свежий
worktree, удалённые контейнеры и `.arcod`, сборка через
`node /tmp/arcod-verify/bin/arcod.mjs`. Ни один не воспроизвёлся — комментарии
с выводом в issue, статус `fixed`.

* #11 — сборка отказывает: `duplicate top-level name "LINES" in impl/replay.mjs and impl/tick.mjs`.
* #13 — `unique Fence.(name, fence)`: вторая пара даёт 409, другое число при том же имени — 201.
* #14 — 409 несёт объявленные поля: `{"error":"Conflict","fence":7,"expiresAt":...}`.

Новые пробелы из 006: #15 (нет count/агрегата) и #16 (в примерах нельзя
прочитать `hits[0]`).

## Перепроверка 18.11.2026 (перед 005)

Закрытых **после** прошлой проверки (18.11.2026, 10:46) нет: #2–#8 закрыты в
07:41–07:42 и уже проверены на чистом состоянии; arcod на `origin/main` с тех
пор не менялся (`8c7c257`). Дополнительно: #3 (литерал списка) подтверждён
новым примером — `acquireAll(["orders/2","orders/1"])` в `examples` парсится и
исполняется, `arcod check` чист, `arcod test` — 5/5.

## Перепроверка 19.11.2026 (перед 007)

Новых закрытых после проверки перед 006 нет. Расхождение в журнале: #9 был
закрыт 18.11 16:32, но стоял `open` — проверен отдельно на чистом состоянии
(19.11.2026, `c72e338`): `arcod build --impl` для `examples/tasks-sql`,
запуск на MySQL 8.4, `POST /v1/tasks` ×2 и `GET /v1/tasks?sort=title` → 200,
порядок `a-task` перед `b-task`, `TypeError: q is not a function` нет.
Комментарий в issue, статус `fixed`.

Новые issue из 007: #17 (аргументы примера при двух path-параметрах),
#18 (`llm.embed`), #19 (`insert` без `id` — тихий 400).

## Перепроверка 19.11.2026 (перед 008)

Закрытых после прошлой проверки нет: #9, #11, #13, #14 закрыты 18.11 и уже
проверены; новых закрытий с тех пор не появилось. Проверка не запускалась —
нечего открывать заново.

Новые issue из 008: #20 (`find` без диапазонов — план по `nextAt` невозможен),
#21 (неизвестная сущность в `io.*` — 500 без диагностики). К #19 добавлен
комментарий с воспроизведением на `Claim` без `id`.

## Проверка 19.11.2026 (перед 010)

Закрытых после прошлой проверки нет: все закрытые (#2–#9, #11, #13, #14) закрыты
18.11.2026, последняя проверка — 19.11.2026 на `c72e338`. Новые наблюдения
добавлены комментариями в #10 и #22; создан #25. Пример 010 — PASS.

## Перепроверка 20.11.2026 (перед 013)

Новых закрытых issue нет: #15–#28 закрыты до 16:30 и уже проверены на
`59ed63e` (раздел «перед 012»), после этого ни один issue не закрывался.

Отдельно про окружение: локальный клон `/Users/chubakur/projects/arcod` был
на `5448fc1` (13.11), а `origin/main` — `59ed63e`. На устаревшем коммите
`arcod build --impl` падает на любом `io.fetch` с «body must not use raw
network» — выглядит как регресс #6, но это старая копия. После
`git merge --ff-only origin/main` сборка проходит. Глобальный npm link не
менялся.

Фидбек из 013:

- новый #34 — `store` не умеет sum/avg, деньги в отчёте считаются вычиткой
  строк (`impl/stats.mjs`);
- #11 — комментарий: тела операций делят модуль, `MAX_ATTEMPTS` в двух
  консьюмерах ломает сборку;
- #12 — комментарий: dunning требует отложенных сообщений, иначе три отказа
  проходят за миллисекунды;
- #32 подтверждён: `io.remote` отдаёт `{status, body}`, в `charge` стоит
  защитный `reply.body ?? reply`.

## Как проверяем

1. `gh issue list -R chubakur/arcod --state all` — ищем закрытые с прошлой проверки.
2. Свежий checkout: `git worktree add --detach /tmp/arcod-verify origin/main`.
3. В примере: остановить и удалить контейнеры, удалить `.arcod`, собрать заново
   через `node /tmp/arcod-verify/bin/arcod.mjs ...` (глобальный `npm link` не трогаем).
4. Повторить шаги из issue.
5. Воспроизвелось → комментарий с выводом и `gh issue reopen`, статус `regressed`.
   Не воспроизвелось → комментарий «проверено на чистом состоянии», статус `fixed`.

## Перепроверка 20.11.2026 (перед 012)

Закрыты после прошлой проверки: #15–#28 (19.11.2026, 16:32–18:30).
Все проверены на чистом состоянии (worktree на `origin/main`, commit
`59ed63e`, без `.arcod` и старых контейнеров, сборка через
`node /tmp/arcod-verify/bin/arcod.mjs`):

- #15, #16, #17, #18, #19, #20, #21, #22, #23, #25, #26, #27, #28 — не
  воспроизводятся, комментарий в issue, статус `fixed`.
- #24 — исходный симптом (MySQL-клиент вместо postgres, зависание
  `/healthz`) ушёл, но postgres не аутентифицируется по SCRAM → новый #29.
- Новые: #29 (postgres SCRAM), #30 (rabbitmq игнорируется),
  #31 (`list<string>` в MySQL JSON), #32 (`io.remote` возвращает конверт),
  #33 (mail-провайдер без эффектов).


## 014-video-platform — перепроверка и новые пробелы (23.11.2026)

Чистое состояние: `git worktree add --detach /tmp/arcod-verify origin/main`,
`f0119d3`; сборка через `node /tmp/arcod-verify/bin/arcod.mjs`; глобальный
npm link не трогался. Перед работой сняты старые контейнеры и `.arcod`.

Перепроверка закрытых:

- **#29** — postgres не аутентифицируется, но уже по-другому: сгенерированный
  сервис падает с `ReferenceError: timingSafeEqual is not defined` в
  `PgConnection.onAuth` (в импорте `node:crypto` метода нет). Issue
  переоткрыт, статус `regressed`.
- **#30** — не воспроизводится: `bind events -> rabbitmq` теперь честно
  валит `check` (`A083`, «no AMQP driver»), тихого memory-fallback нет.
- **#31** — не воспроизводится: `list<string>` в MySQL JSON вставляется
  (`tags: ["x","y"]` в строке).
- **#32** — не воспроизводится: `README_rus.md:476` документирует
  `{status, body}`.
- **#33** — не воспроизводится: `mail`/`mailpit` убраны из таблицы
  провайдеров.
- **#34** — воспроизводится: `io.aggregate` документирован, но в рантайме
  `TypeError: io.aggregate is not a function` (при объявленном
  `store.aggregate`). Issue переоткрыт, статус `regressed`.

Новые пробелы:

- **#36** — параллельные вызовы стора делят одно MySQL-соединение и
  обмениваются наборами строк (`MySqlConnection` с единственным `pending`).
  Пример 014 обходит это одним сообщением на видео и чтением строк вместо
  `count`.
- **#37** — `bind cache -> redis` провижинит контейнер, но `io.save/load`
  пишут в SQL-таблицу `arcod_kv`, `REDIS_URL` не читается; возможность `kv`
  из спеки 014 убрана.

Итог: 014 собран, `smoke.sh` → PASS (mysql + redis queue + s3 + вебхук,
2 консьюмера, ретраи, 409 на дубликат).

## 015-gdpr-erasure — перепроверка и новые пробелы

23.11.2026, чистое состояние: `git worktree add --detach /tmp/arcod-verify origin/main`
(arcod `f0119d3`), старые контейнеры и `.arcod` сняты, сборка через
`node /tmp/arcod-verify/bin/arcod.mjs`, глобальный `npm link` не трогался.

Перепроверка закрытых: новых закрытых с прошлой проверки (23.11.2026, 11:55,
commit `baba94a`) нет — все закрытые arcod-issue закрыты 20.11 или раньше и уже
проверены на чистом состоянии.

Новые пробелы:

- **#38** — операция с именем `request` проходит `check` и `build`, но сервис
  падает на старте: генератор выдаёт `handleRequest` и для операции, и для
  рантайма. Обход — переименовать операцию в `show`.
- **#39** — impl-файлы компилируются в одно пространство имён: одинаковое имя
  функции в двух файлах даёт `duplicate top-level name` только на
  `build --impl`. Общий `lib.mjs`/импорты недоступны.

Итог: 015 собран, `smoke.sh` → PASS (mysql + redis queue + s3 + внешний
комплаенс-шлюз; каскад по трём таблицам, манифест в S3, два консьюмера, ретрай
на 503 от шлюза, 409 на повторный запрос).

## Перепроверка 24.11.2026 (перед 016)

Закрыты после прошлой проверки: #34, #36, #37, #38, #39 (23.11.2026,
19:08–22:11 UTC). Все пять проверены на чистом состоянии: свежий worktree
`origin/main` (`411c01d`), без `.arcod/build` и старых контейнеров, сборка
`node /tmp/arcod-verify/bin/arcod.mjs`, глобальный `npm link` не тронут.

- **#12 (расписание)** — подтверждён на 016: `job` не принимает расписание,
  `workflow` с `cron` не исполняется, закрытие лота остаётся HTTP-тиком
  `POST /v1/admin/close`. Заведённый было #40 закрыт как дубликат #12.
- **#34 (store.aggregate)** — не воспроизводится: на mysql
  `io.aggregate('Account', { field: 'amountCents', op: 'sum' })` вернул 3000,
  с `where: { status: 'paid' }` — 1000; в отчёте 016 оборот ставок = 5300
  сходится с суммой принятых. Статус `fixed`.
- **#36 (общее MySQL-соединение)** — не воспроизводится: 200 параллельных
  `GET /v1/videos/:id` (`fetch` + `find`) при работающем консьюмере, который
  писал 20 строк на видео, — ни одного чужого `videoId`. Статус `fixed`.
- **#37 (kv → redis)** — не воспроизводится: `bind cache -> redis`,
  `io.save` создал ключ `msg:k:a` в контейнере redis, значение пережило
  `docker restart service`. Статус `fixed`.
- **#38 (операция `request`)** — не воспроизводится: `public op request`
  собирается и отвечает 200/404, `handleRequest` не конфликтует. Статус
  `fixed`.
- **#39 (склейка impl)** — не воспроизводится в заявленном виде: общий модуль
  не появился, но `check` теперь даёт `A093` с файлом, строкой и подсказкой
  до сборки. Это ровно второй вариант из ожидания issue. Статус `fixed`.

Итог: 016-auction собран, `smoke.sh` → PASS (mysql + redis queue + почтовый
шлюз; ставки и три отказа, антиснайпинг +120 с, закрытие sold/unsold,
три письма, агрегат оборота, идемпотентный второй тик, 404).

## Перепроверка 24.11.2026 (перед 036)

Закрыты после прошлой проверки: #40 (24.11, 08:47 UTC) и #29 (23.11, 20:38 —
статус в журнале был `regressed`). Проверка на чистом состоянии: свежий worktree
`origin/main` (`4f206dd`), без `.arcod/build` и старых контейнеров, глобальный
`npm link` не тронут.

- **#40** закрыт владельцем как duplicate #12 (`timers: нет отложенного запуска`).
  #12 остаётся открытым; отдельной проверки не требует.
- **#29 (SCRAM)** — не воспроизводится: минимальный postgres-проект без очереди
  (`bind store -> postgres`, `postgres:16-alpine`) отдаёт `/healthz` 200,
  `POST /v1/notes` 201, `GET /v1/notes/:id` 200, в логе postgres ни одного
  `malformed SCRAM`. Статус `fixed`.
- Побочная находка при той же проверке: **postgres + queue** падает на outbox-DDL
  (`published_at BIGINT NULL,\n\n);`), `src/migrate.ts` кладёт пустую строку в
  join для не-mysql диалекта. Новый **#43**, пример 036 собран на MySQL.

Итог: 036-notification-center собран, тесты на чистом arcod `4f206dd`;
`smoke.sh` → PASS (mysql + redis queue + s3 + почтовый шлюз; шаблон и 409,
кампания на 4 адреса, fan-out и deliver консьюмеры, 3 письма с подстановкой,
третья неудача → dead letter, дневная аналитика 3/1, CSV в S3 и обратно,
идемпотентный второй fan-out, 400 и 404).

## Перепроверка 24.11.2026 (перед 017)

Новых закрытых issue после прошлой проверки нет: последний — #40 (24.11,
08:47 UTC, duplicate #12), он уже был разобран в проверке перед 036. Чистый
worktree `origin/main` (`a6863b8`) поднят только под сборку 017.

Итог: 017-contract-signing собран, `smoke.sh` → PASS (mysql + redis queue + s3 +
почтовый шлюз; конверт → два подписанта по очереди → приглашения и напоминание
письмами → seal-консьюмер → манифест verified → подмена документа ломает
подписи → decline со skipped → статистика и 404).
Новый #44 (hash-capability без рантайма), пример обходит через `crypto.subtle`.

## 037-ci-orchestrator — перепроверка и новые пробелы (24.11.2026)

Перепроверка закрытых: новых закрытых после проверки перед 017 нет (последний —
#40, duplicate #12, проверен 24.11). Отдельный чистый checkout не требовался.

Собран 037: MySQL + Redis-очередь + S3 + внешний раннер (`endpoint`), job
`execute` с retry, логи шагов и артефакты в S3, отмена между шагами, 409 на
параллельный прогон, счётчики, dead letter. `smoke.sh` → PASS (успешный прогон
из 3 шагов, лог и артефакт обратно из S3, 409, отмена, failed+skipped,
1/1/1 в статистике, 404).

Новые пробелы:

- **#46** — job нельзя прервать: отмена видна только перед следующим шагом,
  уже отправленный вызов раннера дорабатывает. Пример обходит кооперативной
  проверкой `cancelRequested`.
- **#47** — POST всегда отвечает 201: у `cancel` нет способа объявить 200.
- **#45** закрыт как дубликат #32 (`io.remote` → `{status, body}`); в комментарий
  добавлен новый факт: забытый `body` даёт `NaN` в SQL и ошибку
  `1054 Unknown column 'NaN'`, диагностика уводит в БД.

## 038-email-to-api — перепроверка и новые пробелы (24.11.2026)

Чистое состояние: worktree `origin/main` = `9233d2d`, без `.arcod`, без
контейнеров. Перепроверен единственный закрытый после прошлой проверки issue
с воспроизведением:

- **#43** (postgres + queue: запятая в outbox-DDL) — **fixed**. Сначала
  минимальный `pgprobe2` (postgres + redis, insert + publish), затем
  `038-email-to-api`: миграции `0001..0007` применились, сервис отвечает,
  строки и очередь работают. Outbox-DDL на postgres собирается без запятой
  перед `)`; на mysql остался прежним. Комментарий в #43, reopen не нужен.
- #40 и #45 закрыты как дубликаты (#12 и #32), воспроизведение не требуется.

Собран 038: Postgres + Redis-очередь + S3 + почтовый провайдер (endpoint) +
подписчик (endpoint), два job'а: `ingest` (курсор, дедуп, S3, строки) и
`deliver` (HMAC, retry, dead letter). `smoke.sh` → PASS: маршрутизация,
тело и вложение из S3, подпись, дедуп, две неудачи + успех, dead letter,
replay, 409, 404.

Новые пробелы:

- **#48** — `files.put` только текст: вложение кладётся base64 (+33%), размер
  и sha256 считаются вручную.
- **#49** — dead letter нельзя снять: после replay старая запись остаётся,
  `/v1/dead` растёт вечно.
- **#33** подтверждён как fixed: в `origin/main` провайдера `mail` в таблице
  нет; почта в примере — внешний HTTP-провайдер.
- `#39` (impl склеиваются в один модуль) остаётся проектным решением: `A093`
  ловит коллизию имён, обходим префиксами.

## Перепроверка 24.11.2026 (перед 039) и новые пробелы

Чистое состояние: worktree "origin/main" = 6b5e477, без ".arcod", без контейнеров,
сборка через "node /tmp/arcod-verify/bin/arcod.mjs" (глобальный npm link не трогали).
## Перепроверка 02.12.2026 (перед 065)

Закрытых после прошлой проверки нет: последний закрытый — #87 (01.12, 18:18 UTC),
он уже проверен на `30d128e`. Чистый worktree не требовался.

Новые пробелы этого прогона: #89 (гонка миграций двух sql-сервисов на одном
Postgres — воспроизведена на первом варианте 065, Python падал с
`UniqueViolation pg_type_typname_nsp_index`), #90 (`KV.Get` не видит
`KV.Incr`), #91 (Python-тело без `import hashlib`), #92 (Python A115 на
`sql + kv`). Обходы описаны в README 065; smoke PASS.

Замечание без отдельного issue: `arcod build --impl` не меняет тег
compose-образа, поэтому повторный `docker compose up` поднимает прошлое тело;
smoke делает `docker compose build` перед `up` (ср. закрытый #25).


## Перепроверка 02.12.2026 (перед 066)

Закрытых после прошлой проверки нет: последний — #87 (01.12, 18:18 UTC),
он уже проверен на `30d128e`. Чистый worktree не поднимался — переоткрывать
нечего. arcod на `6040e20`.

066-flag-forge — PASS: 3 рантайма (node+go+python), 6 внешних систем
(postgres, redis, clickhouse, s3, keycloak, mailpit), 3 консьюмера
(Python tally, Node archive, Node finish) и межсервисный вызов Stats.
`check` 0 ошибок, smoke PASS: 40 exposures, 16 конверсий, treatment
z≈3.11, отчёт `text/csv` в S3, письмо в Mailpit.

#89 — **воспроизведён в новом виде**: один SQL-сервис, но два `PgStore`
(`entityStore` и `outboxStore`) одновременно вызывают
`applyMigrations`; на первом старте Postgres пишет
`duplicate key value violates unique constraint "pg_type_typname_nsp_index"`
на `CREATE TABLE "rule"`. Сервис выживает повтором `prepare()`.
Комментарий с шагами добавлен в issue.

#90 — счётчик edge (`io.KV.Incr("eval:<key>", 1)`) читается только
`redis-cli GET`; ни Go `KV.Get`, ни Node `io.get` не видят сырой ключ.
Комментарий в issue.

#91 — Python-телу нужен JSON: агрегат хранится строкой
`"exposures|conversions"`, z-тест считает `variance ** 0.5` вместо
`math.sqrt`. Комментарий в issue.


## Перепроверка 02.12.2026 (перед 067)

Закрытых после прошлой проверки нет: последний — #87 (01.12, 18:18 UTC),
он уже проверен на `30d128e`. Чистый worktree не поднимался — переоткрывать
нечего. arcod на `6040e20`.

067-carbon-registry — PASS: 3 рантайма (node API + python ledger + go guard),
6 внешних систем (postgres, redis, s3, clickhouse, keycloak, mailpit),
3 консьюмера (go guard, node finish, node certify) и архив в OLAP.
Python — единственный SQL-писатель, поэтому гонка миграций #89 не задействована.
`check` 0 ошибок (24 W012), smoke PASS.

Новые пробелы:

- **#93** — Node-адаптер blob пишет `objects/<key>`, Go-кит `BlobGet` читает
  `<key>` без префикса: Go-джоб не видит объект, записанный Node. В примере
  обход — явный префикс `objects/` в теле guard.
- **#94** — `io.actor()` не отдаёт email, хотя токен Keycloak его содержит;
  письмо владельцу требует адрес из тела запроса.

Наблюдение без issue: DTO-типы (`ProjectStats`, `BatchView`, `HoldingsView`,
`ActivityView`) получают пустые таблицы в SQL-чейнджлоге Python-сервиса —
схема замусорена, но на работу не влияет. Транзакции между сущностями нет:
погашение — два условных UPDATE с ручной компенсацией.

## Перепроверка 02.12.2026 (перед 068)

Закрытых после проверки перед 067 нет: последний — #87 (01.12, 18:18 UTC),
он уже проверен на `30d128e`. Чистый worktree не поднимался — переоткрывать
нечего. arcod на `6040e20`.

068-code-forge — PASS: 3 рантайма (node API + go diff + python review),
6 внешних систем (postgres, redis, s3, keycloak, mailpit, CI-хук на хосте),
4 консьюмера (go diff, python review, node finalize, node deliver).
`check` 0 ошибок (11 W012 на пробы), smoke PASS: pull с AKIA/password
блокируется Python-политикой (risk 80), патч Go читается Node-ом из S3,
fast-forward merge, retry после 503 от CI-хука, два письма в Mailpit,
raw-счётчики `forge:reviews`/`forge:blocked`.

Новый #95: Python-кит публикует как `io.publish`, Node/Go — `queuePublish` и
`QueuePublish`; `check` не ловит, первое сообщение ушло в dead letter, pull
остался в `diffing`. Комментарии: #93 (префикс `objects/` нужен в обе
стороны — Go читает Node-ключи с префиксом и пишет патч с ним), #88 (Python
без blob — сводка diff идёт в сообщении), #94 (ownerEmail принимается в теле
createRepo).


## Перепроверка 03.12.2026 (перед 071)

Закрыты после проверки перед 068: #88, #89, #90, #91, #93, #95, #97, #100,
#101, #102 (02.12, 19:11–21:54 UTC). Чистый worktree `origin/main` = `3ece3a6`,
контейнеры и `.arcod` удалены, сборка через `node /tmp/arcod-verify/bin/arcod.mjs`.

Проверка шла тремя пробами: check-only (A122, hashlib, Python blob),
Python-сервис с digest/hmac на живом HTTP и модуль Node+Python+Go на
postgres+redis+minio.

* #88, #89, #90, #91, #93, #95, #97, #100, #101, #102 — **не воспроизводятся**,
  статус `fixed`. Комментарии с выводом в issue.
  #89: Node и Python на одном Postgres, оба `/healthz` 200, advisory lock.
  #93: Node `blobPutBytes('probes/…')` → Go `BlobGet` тот же текст, 16 байт;
  `blobList` показывает ключ без `objects/`.
  #90: `KV.Incr` → `KV.GetRaw` = 1, 2; `KV.Counter` тоже есть.
  #88/#95: Python-джоб читает S3-объект и публикует через `queuePublish`
  (алиас `publish`), dead letter пуст.
  #100/#101: digest/hmac совпали с `hashlib` для `abc` в Node и Python.
  #102: `use module` даёт A122, W023 на `Shared.list` вернулся.

071-identity-vault — PASS: 3 рантайма (Node API + Go issuer + Python risk),
5 внешних систем (postgres, redis, mailpit, Go-подписант, мок списка утечек),
2 консьюмера (Node welcome/applyRisk, Python score) и хеш-цепочка в Redis.
`check` 0 ошибок (12 W012 на пробы), smoke PASS: дубликат 409, неверный пароль
401, токен проверен Go-сервисом, сброс пароля по письму с одноразовым токеном,
старые сессии отозваны, риск 99 → `review` + алерт, dead letter пуст.

Новые пробелы:

- **#103** — Node-сервис с `sql` + `kv` не может `io.counter`:
  `TypeError: store.incrby is not a function`; первая версия логина отвечала
  500 на неверный пароль. Обход: счётчики в Python, Node считает строки.
- **#104** — своя ошибка всегда 500: `error InvalidCredentials` нельзя
  объявить как 401, пришлось взять `Unauthorized`; `Expired` заменён на
  `Conflict`.

Наблюдения без issue: Python `io.get/set` живут под `msg:`, `io.counter` —
по сырому ключу (согласовано с Node, но smoke читает `msg:risk:chain:last`);
Go-тело сравнивает HMAC обычным `==` (нет `crypto/subtle` в импортах), а
секрет подписанта — константа в теле, потому что чтения env у сервиса нет.


## Перепроверка 03.12.2026 (перед 072)

Закрытых после проверки перед 071 нет: последние закрытия — #88–#102
(02.12, 19:11–21:54 UTC), они уже проверены на `3ece3a6`. Чистый worktree не
поднимался — переоткрывать нечего. arcod на `3ece3a6`.

072-teamroom — PASS: 3 рантайма (Node API + Go archiver + Python tally),
5 внешних систем (postgres, redis, minio, keycloak, mailpit), 4 консьюмера
(Go archive, Python tally/digest, Node finalizeArchive/sendDigest).
`check` 0 ошибок (16 W012 на пробы), smoke PASS:
приглашение с одноразовым кодом из письма, live-комментарий по websocket,
вложение из S3 и обратно, присутствие двух пользователей, архив Go-воркером
с SHA-256, markdown-снимок, дайджест Python `comments=1 mentions=2 attachments=1`,
письма об архиве и дайджесте, dead letter пуст.

Новый пробел:

- **#105** — websocket-топик `/ws?topic=room:<id>` не знает
  личности: анонимный клиент получает `ready` и весь текст
  комментариев комнаты, хотя HTTP-операции закрыты `auth op`.
  В примере это ограничение описано, а не закрыто.


## Перепроверка 04.12.2026 (перед 073)

Закрыты после проверки перед 072: #98 (03.12, 19:08 UTC), #103 (19:19),
#104 (20:06). Чистый worktree `origin/main` = `ff1f5f0`, без `.arcod` и
старых контейнеров, сборка через `node /tmp/arcod-verify/bin/arcod.mjs`.

* **#98** — не воспроизводится, `fixed`. Минимальный node+postgres спек:
  `transactional op` вставляет RowA, RowB и дубликат RowB; ответ 409,
  `GET /v1/counts` → `a=0, b=0`. В 073 дубликат SKU откатывает товар:
  storefront 404, stats 0 товаров.
* **#103** — не воспроизводится, `fixed`. `io.counter` в сервисе с
  `sql + kv`: `POST /v1/bump` → `{"n":1}`, повтор → `{"n":2}`; в 073
  просмотры 1→2.
* **#104** — не воспроизводится, `fixed`. `error InvalidCredentials status
  401` → 401; в 073 `SkuTaken status 409` → 409.

073-catalog-hub — PASS: 3 рантайма (Node API + Go media + Python audit),
9 провайдеров и 6 внешних систем (postgres, redis, minio, keycloak, mailpit,
ERP-мок), 4 задания. `check` 0 ошибок (13 W012 на пробы), smoke PASS:
транзакционный откат по SKU, publish, Python-аудит 800 bps, PNG 1×1 через
Go, отказ текстовому файлу, кэш витрины SQL→Redis, просмотры, ERP-остатки,
два письма.

Новые пробелы:

* **#106** — `auth op` с пустым телом отвечает 400 `missing parameter` до
  проверки личности; с полным телом — 401. Схема утекает анониму.
* **#107** — `A126` не видит записи, разрешённые в `effects` сервиса:
  `transactional op` с `io.insert` всё равно получает warning, пока
  `store.insert` не продублирован на операции.

## Перепроверка 04.12.2026 (перед 074)

После проверки перед 073 новых закрытых issue нет: последняя закрытая — #104
(03.12, 20:06 UTC), и она проверена в том же прогоне. Список `--state all
--limit 100` перечитан целиком; чистый worktree не поднимался, потому что
перепроверять нечего.

074-analytics-lake — PASS: 3 рантайма (Node-шлюз и загрузчик, Go-нормализатор,
Python-дайджест), 5 внешних систем (postgres, redis, clickhouse, minio,
mailpit), 4 задания. `check` 0 ошибок (9 W012 на пробы), smoke PASS: дедуп
4+1 дубликат, Go читает raw NDJSON из S3 и пишет clean, ClickHouse 4 события /
3 актора / 1 бот, CSV-отчёт и письмо, Python-дайджест по сырому архиву,
400/404 на плохой ввод.

Новые пробелы:

* **#108** — `kv`: атомарный `claim` (`SET NX`) есть в рантайме, но не в
  capability. Дедуп собран из `has` + `set`, при двух репликах шлюза
  одинаковый `eventId` проходит дважды.
* **#109** — `olap`: `append` принимает одну строку, поэтому пачка из 200
  событий — 200 HTTP-запросов к ClickHouse. Нужен `appendMany`.
* **#96** — комментарий с фактом из 074: `olap` есть только у Node;
  Go-нормализатор и Python-дайджест вынуждены ходить через S3.
* **#76** — комментарий: Go-задание-консьюмер читает S3 (`BlobGetBytes`), но
  `sql` в Go по-прежнему только для операций.

Наблюдение без issue: `io.counter` — `INCRBY` без TTL, поэтому счётчик
нельзя использовать как маркер дедупа (ключ не истечёт). TTL есть только у
`set` с `ttl` в bind.



## Перепроверка 04.12.2026 (перед 067)

Новых закрытых issue после проверки перед 074 нет: последняя закрытая — #104
(03.12, 20:06 UTC), она уже проверена на `ff1f5f0`. Список `--state all
--limit 100` перечитан; чистый worktree не поднимался — перепроверять нечего.
arcod обновлён до `f1eb058` (kit-conformance).

067-bid-exchange — PASS: 3 рантайма (Node Exchange, Go Pacer, Python Billing),
6 внешних систем (postgres, redis, clickhouse, minio, keycloak, mailpit) плюс
три DSP-мока за одним endpoint. `check` 0 ошибок (11 W012, 3 W048), smoke PASS:
аукцион второй цены (160), частотный кап, Go-пейсер доводит `pace:spend` до 320
и публикует `budget_exhausted`, Node ставит кампанию на паузу, клик
идемпотентен, статистика 2/1/320/2 из ClickHouse, Python-счёт на 450 центов с
CSV в S3, два письма, 409/400/404/401.

Новые пробелы:

* **#110** — Python-кит кладёт в рантайм `MIGRATIONS` таблицы для всех типов
  модуля, включая DTO, а эмитированный changelog — только сущности. Два
  SQL-сервиса в одной базе расходятся по версиям общего `arcod_migrations`:
  второй падает с `migration 0003 (auctionresult) was edited after it was
  applied` или отвечает 500 на каждом SQL-запросе. В примере обход: `Billing`
  без sql, снимок дня в S3, строки счёта пишет Node-джоб `persistInvoice`.
* **#111** — W048 («calls X, which can fail, and declares no error») остаётся
  даже когда `io.remote` обёрнут в `try/catch`, хотя hint предлагает именно
  catch в теле.
* **#108** — дополнен примером: частотный кап в 067 собран из `has` + `set`,
  поэтому два параллельных аукциона одного пользователя на разных репликах
  могут оба пройти; атомарного claim в capability нет.



## Перепроверка 04.12.2026 (перед 075)

Новых закрытых issue после проверки перед 074 нет: последняя закрытая — #104
(03.12, 20:06 UTC), она уже проверена на `ff1f5f0`. Список `--state all
--limit 100` перечитан целиком; чистый worktree не поднимался, потому что
перепроверять нечего. arcod обновлён до `f1eb058` (kit-conformance).

075-knowledge-hub — PASS: 3 рантайма (Node Hub, Python Chunker, Go Guard),
5 внешних систем (Postgres, Redis, MinIO/S3, OpenAI-совместимый мок модели,
Mailpit), 4 фоновых задания. `check` 0 ошибок (9 W012 на пробы), smoke PASS:
пространство и ключ, три документа, Python режет на окна 40/10 и публикует
два указателя, Node делает один `embed` на документ и пишет JSONB-векторы,
Go помечает документ с `AKIA…` как flagged, точный косинус ставит документ
про векторную БД первым, ответ приходит с тремя цитатами и usage, два письма.

Новые пробелы:

* **#112** — в Go-теле нет `regexp`: allowlist импортов не добавляет его,
  поэтому content guard ищет приватные ключи, AWS-ключи и номера карт
  вручную (`strings.Contains` + счётчик цифр). `regexp` — чистый stdlib и
  не нарушает sandbox.
* **#96** — комментарий с фактом из 075: `llm` объявлен только у Node;
  Python-чанкер и Go-гард не могут ни `embed`, ни `chat`, поэтому гард
  лексический, а не семантический.

Наблюдения без issue:

* `list<float>` в сущности на `sql` — это `JSONB`; `io.find` возвращает
  массив чисел, так что вектор можно хранить рядом с текстом.
* `io.chat` отдаёт `usage: {prompt, completion, total}` (не
  `prompt_tokens`), и это совпадает с README.
* ANN нет: поиск — точный скан до 5000 чанков; для больших пространств нужен
  pgvector или отдельный vector-провайдер.


## Перепроверка 07.12.2026 (перед 076)

Чистое состояние: `git worktree add --detach /tmp/arcod-verify origin/main`,
arcod `2c710c0`; старые контейнеры и `.arcod` удалены, сборка через
`node /tmp/arcod-verify/bin/arcod.mjs`, глобальный `npm link` не трогался.

Закрыты после проверки 04.12: #76, #92, #94, #96, #99, #105–#112.
Проверены на 076 (или минимальным спеком) и в комментариях issue:

* #76, #93, #96, #112 — **fixed**: Go `opScreen` читает `receipts/<id>.json`,
  записанный Node, **без** префикса `objects/`; `regexp` импортируется сам.
  076 smoke: карта в memo → `flagged`, `card_number`, risk 60.
* #92 — **fixed на check**: Python `uses store: sql` + `uses cache: kv`
  больше не даёт A115; нужен явный `io.sql.*` / `io.kv.*` (A135). Runtime
  Python sql блокирован #110.
* #94 — **fixed**: `actor().email` пишется в счёт, письмо уходит на
  ann@example.com; тело email не передаёт.
* #99 — **fixed**: `ANY /v1/echo/*` + `request()` отдают method=GET,
  path, suffix=/check, query, `x-api-key`.
* #105 — **fixed для Authorization**: аноним 401, чужой 403, владелец 101.
  Браузерный `?token=` ломается — новый #114.
* #106 — **fixed**: анонимный `POST /v1/accounts` с `{}` → 401, не 400.
* #107 — **fixed**: `auth transactional op topUp` без `effects:` на
  операции, запись разрешена только блоком сервиса; `check` 0 ошибок.
* #108 — **fixed**: два одновременных `topUp` с одним ключом → баланс
  +10000 один раз, второй ответ `duplicated:true`.
* #109 — **regressed, переоткрыт**: `io.olapAppendMany` объявлен и
  генерируется, но `makeIo` его не выставляет: job падает
  `io.olapAppendMany is not a function` и уходит в dead letter. 076
  обходит `io.olapAppend` в цикле.
* #110 — **regressed, переоткрыт**: Python sql-сервис встраивает DTO
  (`AccountAck` → `accountack`, `Analytics`, `Echo`, `JobAck`, `Quote`,
  `Receipt`, `Stats`, `TransferAck`, `TransferEvent`, `OpenInput`) в
  `MIGRATIONS`; второй сервис на общей базе падает:
  `migration 0003 (accountack) was edited after it was applied: checksum
  mismatch`. 076 обходит: Python не объявляет sql и читает снимок из S3.
* #111 — **fixed**: тело с `try/catch` вокруг `io.remote` даёт 0 W048;
  при 503 от FX-мока отвечает fallback 200 (rate 10000).

076-payment-ledger — PASS: 3 рантайма (node+go+python), 7 внешних систем
(postgres, redis, s3, clickhouse, keycloak, mailpit, FX-мок), 5 заданий.
`check` 0 ошибок. Новые #113 (Python без csv) и #114 (websocket ?token=).
## Перепроверка 07.12.2026 (перед 078)

Закрытых после проверки 07.12 (arcod `2c710c0`) нет: последние закрытые —
#76 и #94 от 05.12, они уже проверены на чистом состоянии. Новые пробелы
078: #115 (лимит тела 64 КиБ игнорирует `bytes(max)`) и #116 (бинарный
`io.digest` в Node).
## Перепроверка 07.12.2026 (перед 079)

Закрытых после проверки перед 078 нет: последний закрытый — #94 (05.12,
19:07 UTC), он уже проверен на чистом состоянии (2c710c0) в прогоне 076.
Список --state all --limit 100 перечитан; чистый worktree не поднимался.

079-schedule-forge — PASS: 3 рантайма (Node Api, Go Planner, Python Analyst),
6 внешних систем (postgres, redis, s3, keycloak, mailpit, мок шлюза доставки),
7 фоновых заданий. check 0 ошибок, smoke PASS: тик-цикл, 3 батча, 503 →
отложенный ретрай (4 попытки), Python-отчёт, пауза, ручной прогон, провал
мёртвого шлюза с письмом, cron nextAt на пятиминутной границе.

Пробелы: #119 (blob без стриминга) и #120 (нет `onStart` — тик-цикл не
поднимается сам после потери цепочки); #117 (Go-кит уже, чем Node)
подтверждён комментарием: Planner/Collector не могут писать `ScheduleRun`
через entity-API (доступен kv-фасад и сырой `PG.Query`).
#90 подтверждён комментарием: Go KV.Set пишет msg:<key>, KV.Incr — сырой
ключ, KV.Get видит только msg:; коллектор читает счётчики через GetRaw.
#12/#40 — cron-раннера по-прежнему нет, часы собраны из publishLater.
#110 — Python без SQL, отчёт считается из summary в S3.

## Перепроверка 07.12.2026 (перед 077)

Закрыты после проверки перед 079: #92 (05.12) и #94 (05.12). Оба проверены на
чистом состоянии (arcod `2c710c0`): #92 — минимальный Python-сервис с `sql` и
`kv`, A115 снят, голое имя стора даёт A135, а `io.sql.*`/`io.kv.*` — 0 ошибок;
#94 — 076, `ownerEmail` берётся из `io.actor().email`, письмо пришло в Mailpit.
Комментарии с выводом в issue, статус `fixed`. Чистый worktree не понадобился:
предыдущий прогон уже снял его после проверки.

077-factory-oee — PASS: 3 рантайма (Node Api, Go Edge, Python Quality), 7
внешних систем (postgres, redis, s3, clickhouse, keycloak, mailpit, ERP-мок),
3 консьюмера. `check` 0 ошибок (15 W012), smoke PASS: 39 good, 130 s простоя,
Cp/Cpk `capable`, OEE > 0, повторный rebuild не удваивает rollup.

Пробелы: #109 (appendMany нет; `loadOee` пишет по строке) подтверждён
комментарием; новый #118 (у `analytics.append` нет ключа идемпотентности —
окно между append и флагом `oeeLoaded` в Postgres не закрыть). #110 — Python
оставлен на blob+kv, `Inspection` пишет Node.

## Аудит README 07.12.2026 (все 62 проекта)

Проверены разделы «Опыт использования Arc» / «Чего не хватило» на пункты
без номера issue.

**Новые issue (подтверждены README):** #121 — 060 (шаг саги только HTTP,
`internal op` нет); #122 — 071 (в Go allowlist нет `crypto/subtle`); #123 —
074 (`io.counter` без TTL); #124 — 075 (нет ANN/vector-провайдера); #125 —
041 (нет `geometry`/пространственных предикатов); #126 — 055 (нет
поддерживаемой композиции нескольких модулей).

**Покрыто существующими, ссылки добавлены:** 006 → #98; 040 → #52/#53;
046 → #12; 052 → #28; 065 → #100; 067 → #98/#110; 078 → #117/#119;
015 → #100; 051 → #100; 072 → #87/#90.

**Устаревшие утверждения исправлены:** 004 — `enum`/`union` уже есть;
017 — `map<K,V>` уже есть; 051 — `io.hmac`/`io.digest` уже есть (#100);
055/058/064/078/079 — Go SQL это postgres kv-фасад + `PG.Query` без
entity-CRUD (#117), а не «SQL нет».

**Ограничения примеров, issue не нужен:** 006 (стемминг), 042 (дебаунс),
043 (два kv), 044 (debounce job), 064 (polling завершения), 065 (текстовый
документ/аудит), 072 (display name), 073 (resize/кэш), 074 (кэш отчёта,
mail, retention), 075 (smoke/chunker/bytes), 078 (Python job params). W012 —
принятая норма.

## Прогон 08.12.2026 — 080-data-room

Перепроверены на чистом состоянии (worktree `/tmp/arcod-verify`, arcod `24c836e`)
все закрытые после прошлой проверки: #113, #114, #115, #116, #117, #118, #119,
#121, #122, #123.

**Не воспроизводится (fixed):** #113 — Python `import csv`, манифест собран;
#114 — websocket `?token=` отвечает 101 там же, где заголовок; #116 —
`io.digest('sha256', Buffer)` совпал с `shasum` на 0xFF; #117 — Go-кит
читает blob стримом, пишет рекорд-вербы и `OlapAppend`; #119 — `BlobOpen`
и `blobPutStream` работают на 8.5 MiB; #121 — сага из `internal op` без
маршрутов; #122 — `crypto/subtle` проходит check; #123 — `io.counter(...,
900)`: повторная доставка вердикта не отправила второе письмо, TTL ключа 886–896 s.

**Воспроизвелось (regressed, переоткрыты):** #115 — `bytes(max: 16mb)`
даёт 64 КиБ, если байтовый параметр не первый (`roomId` первым → `BODY_LIMITS
{}`, 11.9 MB тело → 400); после перестановки `content` первым — `max:
16777216` и 201. #118 — `insert_deduplication_token` уходит, но таблица
`MergeTree` (не Replicated), три rescan дали три строки; прямой HTTP-insert с
тем же токеном — тоже три.

**Новые issue:** #127 — Go-рекорд-вербы берут имя типа quoted identifier
(`"Document"` вместо `document`, 42P01, dead letter); #128 — Python-тело
не может импортировать `io`, `csv.writer` требует `StringIO`, пришлось
писать `_Sink`.

### README «Чего не хватило» → issue

| Пункт README | Issue |
|---|---|
| bytes(max) только на первом параметре | #115 (переоткрыт) |
| Go record verbs: имя таблицы по типу, `"Document"` | #127 |
| olap idempotencyKey на MergeTree не дедуплицирует | #118 (переоткрыт) |
| Python без `io.StringIO` для `csv.writer` | #128 |
| internal op/сага только в Node (A140) | #121 |
| нет стриминга ответа-файла, `blobReadStream` копится в Buffer | #119 |
| large upload только через base64 в теле, нужен presigned | #97 |

| Issue | Что | Воспроизведение | Статус | Проверено |
|---|---|---|---|---|
| [#127](https://github.com/chubakur/arcod/issues/127) | go: record verbs пишут таблицу как `"Document"`, postgres 42P01 | 080, Go `scan` → `StoreUpdate("Document", …)` | open | 08.12.2026 |
| [#128](https://github.com/chubakur/arcod/issues/128) | python: нет `io.StringIO` — `csv.writer` собирают через свой `_Sink` | 080, `impl/Indexer/manifest.py` | open | 08.12.2026 |
| [#115](https://github.com/chubakur/arcod/issues/115) | bytes(max) не применяется, если параметр не первый | 080, upload с `roomId` первым | regressed (переоткрыт) | 08.12.2026 |
| [#118](https://github.com/chubakur/arcod/issues/118) | olap append: idempotency key на MergeTree не дедуплицирует | 080, три rescan → три строки | regressed (переоткрыт) | 08.12.2026 |


## Перепроверка 08.12.2026 (перед 081)

Закрытых после прогона 080 (arcod `24c836e`) нет: самый поздний `closedAt` —
#117 (07.12 22:52 UTC), остальные закрытия 07.12 (#113, #114, #116, #119, #121,
#122, #123) уже проверены на чистом состоянии в прогоне 080. Список
`--state all --limit 200` перечитан; worktree не поднимался, потому что новых
закрытий нет.

## Прогон 08.12.2026 — 081-customs-clearance

081-customs-clearance — PASS: 3 рантайма (Node Api, Go Classifier, Python
Screener), 7 внешних систем (postgres, redis, s3, clickhouse, keycloak,
mailpit, мок таможенного шлюза), 4 консьюмера, `check` 0 ошибок. Smoke PASS:
чистая декларация (главы 84/85, пошлина 5960, VAT 23592, entry number, CSV
evidence), denied-party score 100 → inspection без вызова шлюза, отказ шлюза,
503 → ретрай очереди и cleared, повторный submit → 409, rollup по главам,
4 письма.

Пробелы: новый #129 (Go-хелпер в отдельном файле отклоняется); #127 подтверждён
комментарием (Go record verbs: `DeclarationLine` → `declarationline`); #128
подтверждён комментарием (`import io` отклоняется, для `csv.writer` нужен
свой `_Sink`). `list<Party>` как параметр операции работает и таблицу не
создаёт — обходной `deniedJson: string` не нужен.

### README «Чего не хватило» → issue

| Пункт README | Issue |
|---|---|
| Go-хелпер в отдельном файле без `func op<Name>` не собирается | #129 (новый) |
| Go-рекорд-вербы: имя таблицы — lower(type) без snake_case | #127 (комментарий) |
| Python без `import io`/`StringIO` для `csv.writer` | #128 (комментарий) |

| Issue | Что | Воспроизведение | Статус | Проверено |
|---|---|---|---|---|
| [#129](https://github.com/chubakur/arcod/issues/129) | go: helper-only body file refused | 081, `impl/Classifier/helpers.go` + `build --impl` | open | 08.12.2026 |
| [#127](https://github.com/chubakur/arcod/issues/127) | go: record verbs need lower(type) table name | 081, `StoreUpdate("declarationline", …)` | open (подтверждён) | 08.12.2026 |
| [#128](https://github.com/chubakur/arcod/issues/128) | python: no `io` import, csv.writer needs a sink | 081, `impl/Screener/screen.py` | open (подтверждён) | 08.12.2026 |


## Прогон 08.12.2026 — 082-crew-rotation

Перепроверка закрытых: после прогона 081 новых закрытий нет. Последние закрытия —
#123/#121/#119 (07.12 20:14–21:18 UTC) и #117 (07.12 22:52 UTC); они уже проверены
на чистом состоянии в прогоне 080/081. `gh issue list --search "closed:>=2026-12-08"`
пуст, поэтому worktree и контейнеры для перепроверки не поднимались — проверять нечего.

082-crew-rotation — PASS: 3 рантайма (Node Api, Go Auditor, Python Scorer),
6 внешних систем (postgres, redis, s3, keycloak, mailpit, crew desk mock),
3 консьюмера, `check` 0 ошибок. Smoke PASS: 401 анониму, 3 члена экипажа,
6 допусков, ротация SVO (3 рейса из crew desk, 260 block, 990 duty), двойное
назначение → 409, публикация → blocked: 2 нарушения (просроченный medical C-102,
duty 990 > 780), fatigue 100, CSV из S3, crew desk не вызван. Ротация LED:
2 рейса, 320 duty, 0 нарушений, fatigue 42, ack ACK-1 → published. Повторная
публикация → 409, 3 письма blocked + 2 published, итоги 3/2/1/1/2/440.

Пробелы: #110 подтверждён комментарием (три SQL-сервиса в одной базе: узкий план
Python из #75 против полного плана Node/Go → checksum mismatch; Scorer оставлен
без `store: sql`). Новый #130 — `check` проходит на модуле, который гарантированно
не запустится. #127, #128, #129 подтверждены комментариями.

### README «Чего не хватило» → issue

| Пункт README | Issue |
|---|---|
| Три SQL-сервиса в одной базе: общий `arcod_migrations`, разные планы → checksum mismatch | #110 (комментарий) |
| `check` не видит расходящиеся планы миграций SQL-сервисов | #130 (новый) |
| Go-рекорд-вербы: имя таблицы `lower(type)` без snake_case | #127 (комментарий) |
| Python: нет `io.StringIO` для `csv.writer` (import csv уже работает) | #128 (комментарий) |
| Go-хелперы только в файле операции; `helpers.go` отклонён | #129 (комментарий) |

| Issue | Что | Воспроизведение | Статус | Проверено |
|---|---|---|---|---|
| [#130](https://github.com/chubakur/arcod/issues/130) | check: расходящиеся планы миграций SQL-сервисов проходят, падение в рантайме | 082, `check` + `run` | fixed (проверено 09.12, f775e79: A141 на плане Scorer) | 09.12.2026 |
| [#110](https://github.com/chubakur/arcod/issues/110) | python sql в одной базе с Node/Go: общий ledger, checksum mismatch | 082, `Scorer` с `store: sql` | open (подтверждён) | 08.12.2026 |
| [#127](https://github.com/chubakur/arcod/issues/127) | go: record verbs и lowercase-имя таблицы | 082, `StoreFetch("rotation", …)` | fixed (проверено 09.12, f775e79: `StoreUpdate("Document")` → 200) | 09.12.2026 |
| [#128](https://github.com/chubakur/arcod/issues/128) | python: нет `io.StringIO`, csv через свой `_Sink` | 082, `impl/Scorer/fatigue.py` | open (подтверждён) | 08.12.2026 |
| [#129](https://github.com/chubakur/arcod/issues/129) | go: helper-only файл отклоняется | 082, `impl/Auditor/helpers.go` | fixed (проверено 09.12, f775e79: файл склеен; A138 на `package`) | 09.12.2026 |

## Прогон 08.12.2026 — 083-telehealth

Перепроверка закрытых: после прогона 082 новых закрытий нет
(`gh issue list --state closed --search "closed:>=2026-12-08"` пуст; последнее
закрытие — #117, 07.12 22:52 UTC). Все #113–#123 уже проверены на чистом
worktree `24c836e` в прогонах 080/081. В smoke 083 заново подтверждены #113
(Python-тело `import csv`) и #114 (websocket `?token=` → `ready`), регрессий нет.

083-telehealth — PASS: 3 рантайма (Node Api, Go Pharmacist, Python Claims),
6 внешних систем (postgres, redis kv+queue+stream, s3, keycloak, mailpit, мок
страховщика/видео), 5 консьюмеров. Сценарий: регистрация, покрытие 2500,
напоминание, отказ `M-DENY`, видео-комната, `?token=` websocket, claim 10500/1500,
Go одобряет `amoxicillin` и отклоняет `penicillin`. `check` 0 ошибок
(13 W012 — нет примеров), smoke PASS.

Пробелы: **#131** — endpoint-URL получает только front-сервис, Go/Python-консьюмер
не может вызвать внешнего вендора (`INSURER_URL is empty`); обход — вендоры
зовёт Node. **#132** — Node `io.publish` (stream) и `io.queuePublish` (queue)
молча взаимозаменяемы; `claim_requested` через `io.publish` не дошёл до Python,
`check` молчал.

### README «Чего не хватило» → issue

| Пункт README | Issue |
|---|---|
| endpoint URL только у front-сервиса; Go/Python не могут вызвать внешний сервис; `uses Insurer: endpoint` → A009/A115 | #131 (новый) |
| Node `io.publish` — stream, `io.queuePublish` — queue; Python `io.publish` — queue; перепутанный глагол проходит `check` и теряет сообщение | #132 (новый) |

| Issue | Что | Воспроизведение | Статус | Проверено |
|---|---|---|---|---|
| [#131](https://github.com/chubakur/arcod/issues/131) | compose: endpoint URL есть только у front-сервиса | 083, Go `io.Call` / Python `io.remote` | fixed (проверено 09.12, f775e79: `VENDOR_URL` у всех трёх; 084 Python → CityPay) | 09.12.2026 |
| [#132](https://github.com/chubakur/arcod/issues/132) | check: Node stream/queue publish неразличимы | 083, `claim_requested` через `io.publish` | fixed (проверено 09.12, f775e79: W056) | 09.12.2026 |

## Прогон 09.12.2026 — 084-municipal-permits

Перепроверка закрытых: после прогона 083 (08.12) закрыты **#124** (08.12 20:17),
**#130** (08.12 22:11), **#131**, **#132**, **#127**, **#129** (09.12 07:25–07:46).
Чистый worktree `origin/main` = `f775e79`, `.arcod` и старые контейнеры сняты,
сборка через `node /tmp/arcod-verify/bin/arcod.mjs`; глобальный `npm link` не
трогался. Комментарий с выводом — в каждом issue; ни один не воспроизвёлся.

* **#124 fixed** — `arcod providers` показывает `vector / pgvector`; минимальный
  спек с `uses index: vector(dim: 3)` проходит `check` и даёт
  `pgvector/pgvector:pg16` + `VECTOR_URL`.
* **#127 fixed** — Go-only sql: `StoreUpdate("Document", …)` → 200, строка
  `document` обновилась; в ките `storeTables{"Document":"document"}`.
* **#129 fixed** — `impl/Classifier/helpers.go` без тела операции склеивается в
  `ops.go`, `build --impl` проходит. `check` ловит `package` в теле (A138), но
  сообщение называет валидный Go-файл «not valid Go» — отмечено комментарием.
* **#130 fixed** — возвращённый `uses store: sql` у Python Scorer даёт 10
  ошибок A141 в `check`, `build` отказывается. Побочный эффект — новый **#133**:
  A141 блокирует и исходный 082.
* **#131 fixed** — `VENDOR_URL` есть у front, Go и Python; в 084 Python-консьюмер
  `FeeDesk` вызывает CityPay из своего контейнера (503 → retry → счёт).
* **#132 fixed** — W056 называет `io.publish` на queue-топике и предлагает
  `io.queuePublish`; это warning, exit code 0.

084-municipal-permits — **PASS**: 3 рантайма (Node Api, Python FeeDesk, Go
Inspector), 6 внешних систем (postgres, redis queue+kv, s3, keycloak, mailpit,
мок CityPay), 5 job'ов. Сценарий: заявка → Python считает пошлину 21900 и
открывает счёт (первый вызов шлюза 503, ретрай) → напоминание письмом →
PNG 70 байт через `bytes` → оплата 21900 и 409 на повтор → Go читает объект,
проверяет magic и зоны → разрешение `PM-2026-…` в публичном реестре; вторая
заявка (event 600 sqm, битый «PNG») → `rejected` с findings. `check` 0 ошибок,
smoke PASS.

Пробелы:

* **#133** — A141: модуль 082, собиравшийся на `24c836e`, свежим компилятором
  не собирается; «отдельный sql alias» означает вторую базу, read-only SQL
  потребителя нет.
* **#134** — `bytes`-параметр это base64-текст: `max` считает символы, реальный
  потолок 3/4 объявленного (2 MiB фото не проходит), +33 % трафика.

### README «Чего не хватило» → issue

| Пункт README | Issue |
|---|---|
| A141: второй SQL-сервис с другим планом ломает `check`/`build`; 082 больше не собирается; нет read-only/merge режима | #133 (новый) |
| `bytes`-параметр — base64-текст: `max` считает закодированную длину, 2 MiB бинарника не проходит, +33 % | #134 (новый) |
| Go helper-only файл не должен объявлять `package`; A138 называет валидный Go «not valid Go» | #129 (комментарий, перепроверка) |


## Прогон 09.12.2026 — 085-ev-charging-network

Перепроверка закрытых: после прогона 084 новых закрытых issue нет — последние
`closedAt` это #129 и #127 (09.12, 07:40–07:46 UTC), они уже проверены на чистом
worktree `f775e79` в прогоне 084. Чистый worktree не поднимался, переоткрывать
нечего.

085-ev-charging-network — **PASS**: 3 рантайма (Node Api, Go Auditor, Python
Settler), 7 внешних систем (postgres, redis queue+kv, s3, keycloak, mailpit,
clickhouse, мок роуминг-хаба), 6 job'ов. Сценарий: оператор ставит две станции →
водитель авторизуется в хабе и занимает коннектор → второй получает 409, чужой
токен 403 → стоп 1000→4800 Wh = 3800 Wh / 95 c → Go читает манифест, сверяет
дельту с power×time и пишет аудит → сессия settled, письмо-чек → партнёр постит
CDR 3800 Wh / 95 c → Python матчит, дубль externalId 409, CDR 900 Wh disputed →
Python собирает CSV-отчёт оператора из манифестов → ClickHouse отдаёт 1 / 3800 /
95 → скачок 199000 Wh на 11 кВт уходит в review с «energy exceeds power x time».
`check` 0 ошибок, smoke PASS.

Пробелы:

* **#135** — первая версия `startSession` брала `io.claim('station:busy:<id>')`
  до вызова хаба; отказ 403 вызывал `io.del`, но claim пишется в raw-ключ, а
  `del` — в `msg:`, поэтому коннектор оставался занят весь TTL (2 ч), следующий
  валидный старт получал 409. `check` молчал. Обход — условный
  `updateWhere(Station, {id, status:'available'}, {status:'charging'})`, без claim.
* **#136** — Go-доки показывают `io.QueuePublish(topic, message)` как statement,
  но функция возвращает `(id, error)`; скопированная форма валит сборку
  `assignment mismatch: 1 variable but io.QueuePublish returns 2 values`.

### README «Чего не хватило» → issue

| Пункт README | Issue |
|---|---|
| kv claim нельзя отпустить: `io.claim` — raw-ключ, `io.del` — `msg:`; отказ держит коннектор весь TTL | #135 (новый) |
| Go docs: `io.QueuePublish(topic, message)` как statement, а возвращает `(id, error)`; документированная форма не собирается | #136 (новый) |

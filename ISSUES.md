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
| [#109](https://github.com/chubakur/arcod/issues/109) | olap: `append` принимает одну строку — пачка из 200 событий это 200 HTTP-запросов | 076, `loadAnalytics` | fixed (проверено 15.12, 4303d21: `io.olapAppendMany`, test/olap-append-many) | 07.12.2026 |
| [#110](https://github.com/chubakur/arcod/issues/110) | python: sql-сервис тащит DTO-таблицы в MIGRATIONS — второй SQL-сервис падает на общем `arcod_migrations` | 076, `Books` на sql до обхода | fixed (проверено 15.12, 98ba706: DTO-таблицы не в MIGRATIONS, test/check-shared-sql) | 07.12.2026 |
| [#111](https://github.com/chubakur/arcod/issues/111) | check: W048 срабатывает на `io.remote` внутри `try/catch`, хотя подсказка предлагает именно catch | 076, `quote` + FX 503 | fixed (проверено 07.12, 2c710c0: W048 нет, fallback 200) | 07.12.2026 |
| [#112](https://github.com/chubakur/arcod/issues/112) | go: тело не может использовать `regexp` — content guard ищет секреты вручную | 075, `impl/Guard/scan.go` | fixed (проверено 07.12, 2c710c0: `regexp` в allowlist) | 07.12.2026 |
| [#113](https://github.com/chubakur/arcod/issues/113) | python: тело не может импортировать `csv` — выписка собирается вручную | 076, `impl/Books/statement.py` | fixed (закрыт; 086 импортирует `csv`/`StringIO`) | 14.12.2026 |
| [#114](https://github.com/chubakur/arcod/issues/114) | stream: `?token=` проверяет JWT, но `canJoin` видит `io.actor() === null` — владельцу 403 | 076, `/ws?topic=account:<id>&token=…` | fixed (проверено 15.12, 41c5882: `?token=` даёт actor в `canJoin`, test/stream-auth) | 07.12.2026 |
| [#115](https://github.com/chubakur/arcod/issues/115) | http: тело-`bytes` больше 64 КиБ отбивается 400, если операция не называется `create`; объявленный `max` игнорируется | 078, `createSnapshot` с `max: 1mb`, тело 176 КБ | fixed (проверено 14.12, 98ba706: bytes вторым параметром, 173 КБ → 202, 1.6 МБ → 400) | 14.12.2026 |
| [#116](https://github.com/chubakur/arcod/issues/116) | hash: Node `io.digest` приводит Buffer к строке — sha256 бинарных байтов неверен | 078, `restoreObject` → `io.digest` | fixed (проверено 15.12, f5c0bc9: `io.digest` по сырым байтам, test/digest-vectors) | 07.12.2026 |
| [#117](https://github.com/chubakur/arcod/issues/117) | go: Go-кит уже, чем Node — SQL/OLAP/mail недоступны, «Go — единственный писатель таблицы» не собрать | 078; 079, Planner/Collector не пишут `ScheduleRun` | fixed (проверено 15.12, ce50b95: Go-кит получил sql/olap/mail, test/go-sql-live) | 07.12.2026 |
| [#119](https://github.com/chubakur/arcod/issues/119) | blob: нет потокового чтения/записи — большой объект S3 читается и пишется целиком | 079, `Analyst.report`, `createSchedule` | fixed (проверено 15.12, 2c519fa: потоковый blob, test/blob-stream) | 07.12.2026 |
| [#120](https://github.com/chubakur/arcod/issues/120) | lifecycle: нет `onStart`/повторяющегося job — самопубликующийся тик-цикл не переживает потерю цепочки | 079, `Api.tick`/`createSchedule` | fixed (проверено 15.12, 7b98fa7: `every: 300ms` — boot-tick и рестарт без HTTP) | 15.12.2026 |
| [#121](https://github.com/chubakur/arcod/issues/121) | saga: шаг саги — только HTTP-операция, `internal op` нет | 060, шаги `holdFlight`/`bookHotel`/`charge` | fixed (проверено 15.12, bd15bbc: `internal op` шаг саги, test/saga-internal) | 07.12.2026 |
| [#122](https://github.com/chubakur/arcod/issues/122) | go: в allowlist нет `crypto/subtle` — HMAC сравнивается через `==` | 071, `impl/Signer/*` | fixed (проверено 15.12, 5040da3: `crypto/subtle` в allowlist, test/go-body-imports) | 07.12.2026 |
| [#123](https://github.com/chubakur/arcod/issues/123) | kv: `io.counter` без TTL — счётчик не годится в dedupe-маркер | 074, `seen:*` | fixed (проверено 15.12, 42c7715: TTL у `io.counter`, test/kv-counter-ttl) | 07.12.2026 |
| [#124](https://github.com/chubakur/arcod/issues/124) | vector: нет ANN/vector-провайдера — поиск идёт полным сканом | 075, `search` | fixed (проверено 09.12, f775e79: pgvector + `uses index: vector(dim:)`) | 09.12.2026 |
| [#125](https://github.com/chubakur/arcod/issues/125) | geo: нет `geometry`/пространственных предикатов — point-in-polygon вручную | 041, `impl/quote.mjs` | fixed (проверено 15.12, 58ae2a8: geometry/предикаты, test/geo-zone) | 07.12.2026 |
| [#126](https://github.com/chubakur/arcod/issues/126) | module: нет поддерживаемой композиции нескольких модулей — mixed `check` и общие миграции | 055, три рантайма в одном модуле; `include` в `examples/telehealth` | fixed (проверено 11.12, 2bbf35f: check 0 ошибок, build 3 рантайма) | 11.12.2026 |
| [#118](https://github.com/chubakur/arcod/issues/118) | olap: у `append` нет ключа идемпотентности — rollup через Postgres+ClickHouse нельзя повторить ровно один раз | 077, `loadOee`: append → update флага | fixed (проверено 15.12, 4303d21: `idempotencyKey`, test/olap-append-idempotency) | 07.12.2026 |
| [#131](https://github.com/chubakur/arcod/issues/131) | compose: endpoint URL есть только у front-сервиса — Go/Python-консьюмер не может вызвать внешний сервис | 083, Go `io.Call` / Python `io.remote` → `INSURER_URL is empty` | fixed (проверено 09.12, f775e79) | 09.12.2026 |
| [#132](https://github.com/chubakur/arcod/issues/132) | check: Node `io.publish` (stream) и `io.queuePublish` (queue) молча взаимозаменяемы | 083, `claim_requested` через `io.publish` → job не стартовал | fixed (проверено 09.12, f775e79: W056) | 09.12.2026 |
| [#133](https://github.com/chubakur/arcod/issues/133) | check: A141 блокирует сборку модуля, чей второй sql-сервис уже работал (082) | 082, `check` → 5 A141 | fixed (проверено 17.12, b7f7b58: при `Auditor sql(migrations: false)` check 0, build ок, smoke PASS; строка применена к 082) | 17.12.2026 |
| [#134](https://github.com/chubakur/arcod/issues/134) | http: `bytes`-параметр это base64-текст, `max` считает закодированную длину | 084, `uploadEvidence` 2mb | fixed (закрыт 09.12, B286: отказ с числом, min, `x-arcod-unit`; base64-посылка не подтвердилась) | 09.12.2026 |
| [#135](https://github.com/chubakur/arcod/issues/135) | kv: `io.claim` пишет raw-ключ, `io.del` — `msg:`; claim нельзя отпустить, отказ держит станцию весь TTL | 085, denied start → valid start = 409 | fixed (закрыт 09.12, 6d2107d: `claim` и `del` согласованы) | 09.12.2026 |
| [#136](https://github.com/chubakur/arcod/issues/136) | docs: Go `io.QueuePublish` показан как statement, но возвращает `(id, error)` — сборка падает | 085, `build --impl` | fixed (закрыт 09.12, ab147a2: README `io.QueuePublish` с двумя значениями, test/docs-go-signatures) | 09.12.2026 |
| [#137](https://github.com/chubakur/arcod/issues/137) | olap: `bool` в `where` уходит как JSON `true`, ClickHouse отвергает параметр `UInt8` — чтение 503 | 086, `where { serious: true }`; минимальный olap-спек | fixed (проверено 11.12, 2bbf35f: count по `serious: true` = 1) | 11.12.2026 |
| [#138](https://github.com/chubakur/arcod/issues/138) | python: job с одним параметром получает `{param: value}`, Node — голое значение | 086, `checkDiary`; Go+Python джобы на одном Redis | fixed (проверено 11.12, 2bbf35f: оба читают `input["p"]` = alpha) | 11.12.2026 |
| [#139](https://github.com/chubakur/arcod/issues/139) | mail: `to` — один адрес, cc/bcc нет, список через запятую — 400 | 086, письма спонсору и DSMB | fixed (проверено 15.12, 7b98fa7: to-список + cc в одном письме Mailpit) | 15.12.2026 |
| [#140](https://github.com/chubakur/arcod/issues/140) | queue: у топика нет типа — поле payload, не объявленное в job-параметрах, теряется, тело берёт default и ack-ает сообщение молча | 087, `aggregate` без `readingId`: окно не закрылось, ни лога, ни dead-letter; 088, W057 + строка консьюмера | fixed (проверено 11.12, 2bbf35f: W057 на обе публикации, лог у Go и Python) | 11.12.2026 |
| [#141](https://github.com/chubakur/arcod/issues/141) | kit parity: `io.messageId` в Node-job, у Go/Python идентичности доставки нет — дубль #142 | 087, `readingId` пришлось нести в payload | closed, дубль #142 | 10.12.2026 |
| [#142](https://github.com/chubakur/arcod/issues/142) | kit parity: `io.messageId` есть только в Node — Go/Python-консьюмер не видит идентичность доставки | 087, идемпотентность окна через `KV.Claim` по полю payload; 088, Go+Python | fixed (проверено 11.12, 2bbf35f: `MessageID()`/`message_id` = id сообщения) | 11.12.2026 |
| [#143](https://github.com/chubakur/arcod/issues/143) | python: `io.remote` из джоба на холодном старте — `Errno 101`/`-2`, Node и `exec` в том же контейнере получают 200 | 088, `Customs.screen` | fixed (проверено 15.12: живой 088 job 152850681911 PASS; перепроверено 16.12, fdd75e5: копия 088 с `io.remote` в Python-джобе, smoke PASS; 097 Settlement → UtilityMeter) | 16.12.2026 |
| [#144](https://github.com/chubakur/arcod/issues/144) | compose: нельзя объявить дополнительный контейнер (мок внешней системы) | 088, `mocks/customs.mjs` | fixed (проверено 14.12, 98ba706: override переживает build, второй `-f`; живой 090 — мок `society:9096`); авторская часть — #147 | 14.12.2026 |
| [#145](https://github.com/chubakur/arcod/issues/145) | go: сервис не может нести auth/roles — турникет обязан быть публичным, роль не проверить | 089, Turnstile + uses auth/roles → A134/A133 | fixed (проверено 15.12, 7b98fa7: `check` 0 ошибок, в main.go `HasRole`) | 15.12.2026 |
| [#146](https://github.com/chubakur/arcod/issues/146) | impl: arcod impl пишет только Node-тела, для Go/Python нет заглушек по контракту | 089, impl/TicketMill/issueTicket.py, impl/Turnstile/scan.go | fixed (проверено 14.12, 98ba706: go — `skipped`, node/python планируются, прогон не рвётся) | 14.12.2026 |
| [#147](https://github.com/chubakur/arcod/issues/147) | build: `compose.override.yml` в корне модуля не подхватывается — копировать в `.arcod/build` руками | 090, `smoke.sh` + `compose.override.yml` | fixed (проверено 15.12, 7b98fa7: build копирует override сам; 093 без ручного cp) | 15.12.2026 |
| [#148](https://github.com/chubakur/arcod/issues/148) | go: `encoding/csv` нет в allowlist — CSV-валидатор разбирает строки `strings.Split` | 090, `impl/UsageGuard/validate.go` | fixed (проверено 15.12, 7b98fa7: ops.go получает `encoding/csv`) | 15.12.2026 |
| [#149](https://github.com/chubakur/arcod/issues/149) | go: тело операции требует третьего аргумента `actor`, check/build молчат | 091, тела Guard | fixed (проверено 15.12, 7b98fa7: A145 на 2 аргумента, build отказывает) | 15.12.2026 |
| [#150](https://github.com/chubakur/arcod/issues/150) | python: в ките нет OLAP — консьюмер не может писать метрики в ClickHouse (A115) | 094, `ClusterStudy` + `uses analytics: olap` | fixed (проверено 15.12, 2450239: Python OLAP-адаптер, test/python-olap + python-olap-live; перепроверено 16.12, fdd75e5: live Python OLAP в 096, board 3 метрики) | 15.12.2026 |
| [#151](https://github.com/chubakur/arcod/issues/151) | mysql: `index` на строковом поле рендерится как `KEY` по `TEXT` — миграция падает с 1170 | 101, `index Order.state`; в примере индексы убраны | открыт (новая, 18.12) | 18.12.2026 |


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

## Прогон 16.12.2026 — 096-coldchain-guard

Проверка на компиляторе `fdd75e5` (`origin/main`, чистый worktree
`/tmp/arcod-verify`, сборка через `node /tmp/arcod-verify/bin/arcod.mjs`).
Перепроверка закрытых: #150 закрыт 15.12 19:40 UTC после прошлой проверки.
Минимальный Python-сервис с `uses analytics: olap`, `io.olapAppend` и
`io.olapSelect`: `check` 0 ошибок, `build --impl`, live — два
`POST /v1/record` и `GET /v1/daily` → `{total: "30"}`. Комментарий в #150;
не воспроизводится, статус `fixed`.

096-coldchain-guard — **PASS**: 3 рантайма (Node Api, Go Ingest, Python
Assessor), 6 внешних систем (postgres, redis cache+queue, s3, keycloak,
mailpit, clickhouse), 3 консьюмера. Сценарий: 2 площадки, 3 лота; Go читает
NDJSON из S3 и пишет checked; Python считает minor (10 мин / 10 из 100),
major (45 мин / 20 из 40), critical (130 мин / 60 из 60), CSV и ColdMetric
в ClickHouse; Node фенсит Batch queued→assessed, создаёт 3 Excursion,
3 письма Cold-chain alert; запрет release critical, 3 решения disposition
(3 письма), board 2/3/3/3/3/90/1/1/1 и 3 метрики OLAP. `check` 0 ошибок
(13 W012), `smoke.sh` PASS.

Новых issue нет: README «Чего не хватило» покрыт существующими #150 (Python
OLAP, закрыт и перепроверен), #88 (Python blob), #76 (Go blob), #93
(межъязыковой ключ S3) — все проверены этим примером.

### README «Чего не хватило» → issue

| Пункт README | Issue |
|---|---|
| Python-кит не нёс OLAP (A115, `io.olapAppend`) — ColdMetric из Python | #150 (fixed, перепроверен на `fdd75e5`) |
| Python-джоб не читал S3-объект — Assessor читает `checked/<batchId>.json` | #88 (fixed, проверено) |
| Go-консьюмер не читал blob — Ingest читает `readings/<batchId>.ndjson` | #76 (fixed, проверено) |
| Межъязыковой адрес S3-объекта (Node `objects/` vs Go) | #93 (fixed, проверено) |

## Прогон 16.12.2026 — 097-colocation-guard

Проверка на компиляторе `fdd75e5` (`origin/main`, чистый worktree
`/tmp/arcod-verify`, сборка через `node /tmp/arcod-verify/bin/arcod.mjs`;
глобальный `npm link` не трогали). Перепроверка закрытых: #143 закрыт
15.12 20:02 UTC после прошлой проверки (#150 перепроверен в прогоне 096).
В копии 088-container-terminal вернул `io.remote("CustomsGateway", "screen", ...)`
в Python-джоб `Customs.screen` (Node `declareCustoms` только публикует
`customs_requested`), удалил контейнеры и `.arcod`, поднял мок шлюза на
хосте, холодный `run --impl`. Python-консьюмер позвал шлюз на холодном
старте, CSV и счёт записались; `smoke.sh` → PASS (`two boxes in, one duty
invoice, one hold`). Комментарий в #143; Errno 101/-2 не воспроизводится,
статус `fixed`. Worktree удалён.

097-colocation-guard — **PASS**: 3 рантайма (Node Api, Go Metering, Python
Settlement), 7 внешних систем (postgres, redis cache+queue, s3, keycloak,
mailpit, clickhouse, мок UtilityMeter), 3 консьюмера (reading_batch → Go,
meter_checked → Python, assessment_ready → Node job). Сценарий: 2 зала,
3 контракта; minor (30 мин / 250 Wh → 5 центов), major (60 мин / 1200 Wh
→ 22 цента), critical (180 мин / 18000 Wh → 412 центов); Python-джоб зовёт
UtilityMeter через `io.remote` на холодном старте (3 вызова: eu-north ×2,
eu-west ×1); CSV оценки, 3 письма Power overage alert; счёт без оценок 409,
2 счёта (27 и 412 центов) с CSV и письмами, запрет батча на invoiced;
board 2/2/3/3/3/2/19450/439/1/1/1/3. `check` 0 ошибок (16 W012),
`smoke.sh` PASS.

Новых issue нет: README «Чего не хватило» покрыт закрытыми существующими
#143, #150, #131, #93; все подтверждены примерами (комментарии в issue).

### README «Чего не хватило» → issue

| Пункт README | Issue |
|---|---|
| Python-джоб не мог звать внешний HTTP на холодном старте (Errno 101/-2) — Settlement зовёт UtilityMeter через `io.remote` | #143 (fixed, перепроверен на `fdd75e5`) |
| Python-кит не нёс OLAP (A115, `io.olapAppend`) — Settlement пишет PowerMetric в ClickHouse | #150 (fixed, проверено здесь) |
| Compose не отдавал URL внешнего сервиса Python-консьюмеру — Settlement получает `UTILITY_METER_URL` | #131 (fixed, проверено здесь) |
| Межъязыковой адрес S3-объекта (Node `objects/` vs Go) — Node пишет `pdu/…`, Go читает тот же ключ | #93 (fixed, проверено здесь) |

## Прогон 17.12.2026 — 098-airport-slot-coordinator

Проверка на компиляторе `b7f7b58` (`origin/main`, чистый worktree
`/tmp/arcod-verify`, сборка через `node /tmp/arcod-verify/bin/arcod.mjs`;
глобальный `npm link` не трогали). Перепроверка закрытых: #133 закрыт
16.12 19:08 UTC после прошлой проверки. В копии 082-crew-rotation перевёл
Go Auditor на `uses store: sql(migrations: false)`, удалил контейнеры и
`.arcod`, собрал свежим компилятором: `check` 0 ошибок (15 W012),
`build --impl` собирает один `migrations/` без `service-auditor`
чейнджлога, `smoke.sh` PASS (3 рантайма, 6 систем, 3 консьюмера). Ветка
samples не содержала упомянутого в issue коммита 53e9efd, поэтому строку
`migrations: false` применил к 082 в этом репозитории. Комментарий в #133;
не воспроизводится, статус `fixed`. Worktree удалён.

098-airport-slot-coordinator — **PASS**: 3 рантайма (Node Api, Go Capacity,
Python Clearing), 7 внешних систем (postgres, redis cache+queue, s3,
keycloak, mailpit, clickhouse, мок SlotATC), 3 консьюмера. Сценарий:
2 авиакомпании (SU с историей, DP новая), 2 аэропорта (SVO 2 слота/час,
LED 1), 2 сезона (S26/SVO опубликован, W26/LED открыт); 6 заявок:
SU101 2/2 allocated (09L, 240 центов), DP202 waitlisted (час 8 занят),
DP203 1/1 allocated (27R, 120), SU303 rejected/curfew (час 23), DP404 2/2
allocated (240), SU505 partial 3→2 (27R, 240); CSV аллокации, 6 писем
Slot decision, 4 вызова SlotATC (7 слотов), счётчики сезона 6/7/1/1,
CSV расписания из 4 выданных, запрет заявки на published, борд
2/2/2/6/6/3/1/1/1/7/840/6. `check` 0 ошибок (16 W012), `smoke.sh` PASS.

Новых issue нет: README «Чего не хватило» покрыт закрытыми существующими
#143, #131, #150, #76, #93; все подтверждены примером 098 (комментарии в
issue).

### README «Чего не хватило» → issue

| Пункт README | Issue |
|---|---|
| Python-джоб не мог звать внешний HTTP на холодном старте (Errno 101/-2) — Clearing зовёт SlotATC через `io.remote` | #143 (fixed, перепроверен на `b7f7b58`) |
| Compose не отдавал URL внешнего сервиса Python-консьюмеру — Clearing получает `SLOT_ATC_URL` из bind `SlotATC` | #131 (fixed, проверено здесь) |
| Python-кит не нёс OLAP (A115, `io.olapAppend`) — Clearing пишет `SlotMetric` в ClickHouse | #150 (fixed, проверено здесь) |
| Go-консьюмер не читал blob — Capacity читает `seasons/<id>.json` и `requests/<id>.json` | #76 (fixed, проверено здесь) |
| Межъязыковой адрес S3-объекта (Node `objects/` vs Go/Python) — Node пишет `seasons/`/`requests/`, Go читает, Python читает `checked/` | #93 (fixed, проверено здесь) |


## Прогон 17.12.2026 — 099-waste-registry

Проверка на компиляторе `b7f7b58` (`origin/main`, глобальный `arcod` —
symlink на этот checkout; worktree не поднимался, потому что новых закрытых
issue нет). Перепроверка закрытых: после проверки
перед 098 (#133 закрыт 16.12 19:08 UTC, проверен в прогоне 098) новых
закрытых issue нет — все CLOSED имеют closedAt не позже 16.12. Чистый
worktree не поднимался, переоткрывать нечего.

099-waste-registry — **PASS**: 3 рантайма (Node Api, Go Inspector, Python
Monitor), 7 внешних систем (postgres, redis cache+queue, s3, keycloak,
mailpit, clickhouse, мок LandfillGate), 3 консьюмера (manifest_submitted →
Go, manifest_checked → Python, ticket_ready → Node job). Сценарий:
3 перевозчика (ann ETR A,B; dan CCY A,B,C; ben GWN — лицензия истекла
2026-06-30 → submit 409), 2 полигона (PLN 1000 кг, классы A,B, 12 центов/кг;
PLS 500 кг, классы A,B,C, 15 центов/кг); 6 манифестов: M1 accepted 400 кг
(T-PLN-0001, GATE-1, levy 800, fee 5600), M2 rejected class_not_allowed
300 кг, M3 partial 600/100 partial_limit (T-PLN-0002, GATE-2, levy 1200,
fee 8400), M4 accepted 200 кг (T-PLS-0003, GATE-1, levy 400, fee 3400),
M5 rejected daily_limit 100 кг, M6 partial 300/200 partial_limit
(T-PLS-0004, GATE-2, levy 600, fee 5100); CSV талона, 6 писем Waste
manifest decision, 4 вызова LandfillGate (1500 кг), счётчики полигонов
PLN 4/1000/500/14000 и PLS 2/500/200/8500, отчёты CSV обоих полигонов
(по 2 строки, отклонённые не попали), борд
3/2/6/6/2/2/2/1500/700/22500/6. `check` 0 ошибок (14 W012), `smoke.sh`
PASS.

Новых issue нет: README «Чего не хватило» покрыт закрытыми существующими
#143, #131, #150, #76, #93; все подтверждены примером 099 (комментарии в
issue).

### README «Чего не хватило» → issue

| Пункт README | Issue |
|---|---|
| Python-джоб не мог звать внешний HTTP на холодном старте (Errno 101/-2) — Monitor зовёт LandfillGate через `io.remote` | #143 (fixed, перепроверен на `b7f7b58`) |
| Compose не отдавал URL внешнего сервиса Python-консьюмеру — Monitor получает `LANDFILLGATE_URL` из bind `LandfillGate` | #131 (fixed, проверено здесь) |
| Python-кит не нёс OLAP (A115, `io.olapAppend`) — Monitor пишет `EcoMetric` в ClickHouse | #150 (fixed, проверено здесь) |
| Go-консьюмер не читал blob — Inspector читает `sites/<id>.json` и `manifests/<id>.json` | #76 (fixed, проверено здесь) |
| Межъязыковой адрес S3-объекта (Node `objects/` vs Go/Python) — Node пишет `sites/`/`manifests/`, Go читает, Python пишет `tickets/`, Node отдаёт CSV | #93 (fixed, проверено здесь) |



## Прогон 18.12.2026 — 100-pharmacy-network

Проверка на компиляторе `381bb72` (`origin/main`; глобальный `arcod` —
symlink на этот checkout, сборка через `node bin/arcod.mjs`; чистый worktree
не поднимался, потому что новых закрытых issue нет). Перепроверка закрытых:
после проверки перед 099 последний закрытый — #133 (16.12 19:08 UTC, проверен
в прогоне 098); новых закрытых после этой даты нет, открытых issue тоже нет.
Чистый worktree не поднимался, переоткрывать нечего.

100-pharmacy-network — **PASS**: 3 языка (Node Api, Go Labeler, Python
Dispenser + Returner), 7 внешних систем (postgres, redis cache+queue, s3,
keycloak, mailpit, clickhouse, мок Manufacturer), 5 консьюмеров
(`prescription_entered` → Go, `prescription_checked` → Python Dispenser,
`prescription_prepared` → Node job, `return_requested` → Python Returner,
`return_decided` → Node job). Сценарий: 2 филиала (CEN, NOR), 4 препарата
(MED-001 covered 1200, MED-002 not covered 900, MED-003 counterfeit 1500,
MED-004 broken label 500), 6 партий (валидная, FAKE-партия, просроченная,
битый GTIN check digit); 7 рецептов: P1 covered 2×1200 (rebate 50, covered
1410, copay 940), P2 NOR 3×1200 (75/2115/1410), P3 not covered 4×900
(100/0/3500), P4 out_of_stock, P5 expired, P6 counterfeit, P7 invalid_gtin;
3 выдачи, 4 отказа; возвраты: R1 sealed_damage → RMA-0001, credit 120,
restock +2, P1 returned; R2 opened → rejected, P2 остаётся dispensed; повтор
возврата 409; этикетка и акт CSV, 9 писем; Manufacturer stats verifyCalls 4 /
rebate 225 / rmaCalls 2 / credit 120; борд
2/4/7/2/1/4/3/2/1/5850/3525/225/120/3/2. `check` 0 ошибок (17 W012),
`smoke.sh` PASS.

Новых issue нет: на момент написания 100 открытых issue не было, все
используемые возможности (#150, #143, #131, #76, #93) закрыты давно и
подтверждены примером 100 (комментарии в issue).

### README «Чего не хватило» → issue

| Пункт README | Issue |
|---|---|
| Python-кит не нёс OLAP (A115, `io.olapAppend`) — Dispenser и Returner пишут `DispenseMetric`/`ReturnMetric` в ClickHouse | #150 (fixed, перепроверен на `fdd75e5`) |
| Python-джоб не мог звать внешний HTTP на холодном старте (Errno 101/-2) — Dispenser зовёт `Manufacturer.verifyBatch`, Returner — `requestRma` | #143 (fixed, перепроверен на `fdd75e5`) |
| Compose не отдавал URL внешнего сервиса Python-консьюмеру — оба Python-сервиса получают `MANUFACTURER_URL` из bind `Manufacturer` | #131 (fixed, проверено здесь) |
| Go-консьюмер не читал blob — Labeler читает `prescriptions/<id>.json` и `stock/<branch>/<sku>.json` | #76 (fixed, проверено здесь) |
| Межъязыковой адрес S3-объекта (Node `objects/` vs Go/Python) — Node пишет `prescriptions/`/`stock/`/`returns/`, Go читает и пишет `checked/`, Python пишет `prepared/`/`labels/` и акты, Node отдаёт CSV | #93 (fixed, проверено здесь) |

## Пересмотр 18.12.2026 — старые примеры на новых возможностях

Проверка на компиляторе `381bb72` (`origin/main`). `arcod check` прогнан по
всем 100 каталогам: после починки 083 — 0 ошибок. Старые примеры переписаны
там, где новые возможности убирают обходы уже закрытых issue:

- **001** — `examples` с литералами списков (#3): `group_and_expense` и
  `single_member_group_is_rejected`, `arcod test . --impl` — 2 passed.
- **002** — составной `unique Event.(source, key)` вместо ручного kv-ключа,
  `stats` через `io.count`, `GET /v1/dead` через `queueDead` (#7),
  `retry: 2` согласован с `MAX_ATTEMPTS`, `examples` (2 passed),
  `smoke.sh` PASS.
- **008** — тик использует `find` с `in`/`lte`/`order` (#20) вместо
  фильтрации страницы в JS, `health` через `io.count` (#15).
- **009** — `bind store -> postgres` (#24), прямой `io.fetch` (#23),
  восстановлен `GET /v1/reports` с keyset-курсором (#22), `smoke.sh` PASS.
- **010** — атомарное списание остатка через `io.updateWhere(..., { stock: {
  dec } })`, восстановлен `GET /v1/products` (#22), `io.remote` читает
  `{status, body}`, `smoke.sh` PASS.
- **011** — ночной `job retention` с `cron: "0 3 * * *"` (#12) и общий
  `impl/lib/retention.mjs`, ручной `POST /v1/admin/sweep` остался;
  `smoke.sh` PASS.
- **013** — dunning через `io.queuePublishLater` (задержки сжаты до секунд),
  `stats` через `io.aggregate` (#34), `examples` (2 passed), `smoke.sh` PASS.
- **015** — `io.digest('sha256', …)` через capability `hash` (#44),
  `stats` через `io.count`/`io.aggregate`, общий `impl/lib/subject.mjs` (#39),
  дефолт `reason` (#83), `examples` (2 passed), `smoke.sh` PASS.
- **017** — sha256 через `io.digest` вместо `crypto.subtle` (#44),
  `smoke.sh` PASS.
- **083** — новый `check` A141: `Pharmacist` переведён на
  `sql(migrations: false)`; Python `Claims` сам зовёт `Insurer.claims`
  через endpoint (#131), Node сохраняет вердикт и шлёт письмо с `cc` врача;
  smoke использовал прошедшую дату слота — заменена на будущую; `smoke.sh` PASS.

Новых issue нет: всё, что не хватало переписанным примерам, уже закрыто
(#3, #7, #12, #15, #20, #22–#24, #34, #39, #44, #83, #131, #141–#144).

### Второй батч пересмотра 18.12.2026

- **012** — `bind store -> postgres` (#29), `Tech.skills: list<string>` (#31),
  уведомление через `io.mailSend`/#33 вместо `Router.notify`, `smoke.sh` PASS.
- **014** — `stats` через `io.count`/`io.aggregate` (#34), рантаймовый
  `job sweeper` (`every: 300s`, #12) с общим `impl/lib/sweep.mjs`,
  `smoke.sh` PASS.
- **016-auction** — `job closer` (`every: 30s`, #12) и общий
  `impl/lib/closer.mjs`; ручной `POST /v1/admin/close` остался,
  `smoke.sh` PASS.
- **038** — `io.blobPutBytes` для вложений (#48), `io.digest`/`io.hmac`
  вместо `crypto.subtle`, `POST /v1/dead/drop` через `queueDeadDrop` (#49),
  `job poller` (`every: 300s`, #12) с `impl/lib/poller.mjs`,
  `smoke.sh` PASS.

### Третий батч пересмотра 18.12.2026

- **039** — `ack`/`resolve` через условный `io.updateWhere` (#58),
  прямой `io.fetch` (#6), свежие пометки о `olap`/`cron`/`impl/lib`,
  `smoke.sh` PASS.
- **041** — `bind zoneCache -> redis` (#63), `io.get`/`io.set` без конверта
  (#52), `addZone` без pre-check (#54), `smoke.sh` PASS.
- **043** — `bind cursor -> redis` (#63), `io.set` вместо `io.save {b,h}`
  (#52); убран лишний `export` у helper'а `csIsConflict`, из-за которого
  `build --impl` падал с `Identifier 'implCreateStream' has already been
  declared`; `smoke.sh` PASS.
- **045** — `uses mail: mail` + `bind mail -> mailpit`: `deliver`/`remind`
  шлют письма, `job reminderTick` (`every: 60s`, #12) и атомарный
  `runDispatch` через `io.updateWhere`/`find dueAt <= now` (#58),
  `smoke.sh` PASS.
- **046** — `sweep` фильтрует `readyBy <= now` в `io.find` вместо JS,
  пометки о `io.claim`/`queuePublishLater`/`updateWhere`, `smoke.sh` PASS.

### Четвёртый батч пересмотра 18.12.2026

- **047** — `job slaTick` (`every: 60s`, #12) с общим `impl/lib/sweep.mjs`;
  пометки о `kv+sql`/`mail`/`endpoint`, `smoke.sh` PASS.
- **048** — `job slaTick` (SLA-sweep) с `impl/lib/sweep.mjs`; пометки
  о закрытых #64/#48/#12/#60/#63/#58, `smoke.sh` PASS.
- **049** — `job escalationTick` (`every: 60s`) с `impl/lib/sweep.mjs`;
  пометки о #12/#58/#64/#60, `smoke.sh` PASS.
- **050** — `execute` использует `reply.usage.total` в бюджете (#65) и
  `reply.tool_calls` (#66), `openai(baseUrl: localhost)` снова работает
  после #67; дефолт `tools: string = ""` у `createAgent`, smoke ждёт
  async-ошибку инструмента с телом #86 и считает шаги под usage; `smoke.sh` PASS.
- **051** — `resolveCase` через условный `io.updateWhere` (#58),
  `job sweepTick` (`every: 60s`, #12), пометки о #63/#56/#53/#48/#59;
  smoke ждёт асинхронное открытие кейса после declined/review; `smoke.sh` PASS.

### Пятый батч пересмотра 18.12.2026

- **052** — `job plannerTick` (`every: 600s`, #12) через общий
  `impl/lib/planner.mjs`; `POST /v1/planner/run` остался ручным;
  пометки о `transactional op` (#98), файловом ответе (#53),
  `blobPutBytes` (#48), kv рядом с sql (#63); `smoke.sh` PASS.
- **054** — мультиязычный `attempt-multilingual/` проходит `arcod check`
  0 ошибок (#69 закрыт); пометки в README обновлены.
- **055** — пометки о закрытых #69/#70/#71 в README.

### Шестой батч 18.12.2026 (056–061)

В README 056–061 добавлены разделы «Обновление 18.12.2026»: эти примеры уже
писались на близком к текущему Arcod, поэтому переписаны только устаревшие
пометки о закрытых issue (#69–#84, #39, #12/#71/#72/#73/#75/#76/#77/#78/#79/#80/#82/#83/#84).
Код не менялся: все шесть проходят `arcod check` с 0 ошибок. Остальные
062–100 созданы на актуальных возможностях (последний — 100 на `381bb72`),
`check` по всем 100 каталогам — 0 ошибок, новых issue не выявлено.

### Падение CI после пуша (18.12.2026)

`036-notification-center/smoke.sh` проверял dead letter сразу после того, как
consumer записал строке `status=failed`, но до того, как рантайм увёз сообщение
из очереди в DLQ — гонка. Smoke теперь ждёт `GET /v1/dead` (до 30×0.25s), затем
проверяет `total=1`; локальный `smoke.sh` — PASS.

### Формулировка «Чего не хватило» в новых примерах (18.12.2026)

В 096–100 раздел «Чего не хватило» переименован в «На чём построено
(возможности Arcod из закрытых issue)»: открытых issue на момент написания
этих примеров не было, все перечисленные фиксы сделаны давно, и таблица
лишь перечисляет использованные закрытые возможности. В 100 то же самое;
новых issue не требуется.

### Чистка разделов «Чего не хватило» (18.12.2026)

Открытых пробелов в Arcod нет: все 139 issue журнала в статусе fixed. Раздел
README существует только для фиксации реально отсутствующей возможности с
номером issue; после подтверждения фикса он убирается. Поэтому из README
69 примеров (003–095 и 096–100) удалены разделы «Чего не хватило» и
«На чём построено» — они перечисляли давно закрытые issue. Правило
закреплено в корневом README.


## Прогон 18.12.2026 — 101-geofence-pricing

Перепроверка закрытых: `gh issue list --state all` — после проверки перед 099
(последний закрытый #133, 16.12 19:08 UTC, проверен 17.12) новых закрытых
issue нет. Чистый worktree не поднимался.

Идея 065 (geo zones) взята из IDEAS как последняя `todo`: geometry уже есть
после #125 (`geometry` + `contains`/`intersects` в MySQL 8). Система —
доставка по геозонам: MySQL + Redis (KV и очередь) + S3 + Keycloak + Mailpit +
ClickHouse + мок RouteDesk; Node Api (дверь, SQL, геометрия), Go Planner
(потребитель: полигоны, лимиты, KV.Claim), Python Pricer (потребитель:
io.remote, тариф, CSV, io.olapAppend), Node job finalizeOrder (fence, Invoice,
счётчики зоны, письмо). `check` 0 ошибок (11 W012), `smoke.sh` PASS: 2 зоны,
4 заказа (2 priced: 2754 и 6442 цента; 2 rejected: too_far, too_heavy),
2 счёта, 9196 центов выручки, 4 OrderMetric, 2 вызова RouteDesk.

Новый пробел: **#151** — `index Order.state` (строка) в MySQL дал
`TEXT`-столбец с `KEY (state)` и `mysql 1170`; `unique` на строке при этом
рендерит `VARCHAR(191)`. В примере `index Order.state` и
`index Order.dropoffZone` убраны.

### Контроль фидбека (101)

| Пункт README «Чего не хватило» | Issue |
|---|---|
| MySQL: `index` на строковом поле рендерится как `KEY` по `TEXT` — миграция падает с 1170 | [#151](https://github.com/chubakur/arcod/issues/151) |

## Прогон 18.12.2026 — 102-museum-loans

Перепроверка закрытых: `gh issue list --state all` — после проверки перед 101
(последний закрытый #133, 16.12 19:08 UTC) новых закрытых issue нет. Чистый
worktree не поднимался. Открытых issue 8 (#151–#158): #152 (брокеры) и #158
(паритет Go/Python) — стратегические, пример их не блокируют.

Идея 091 (museum loans) добавлена в IDEAS, поскольку todo-строк не осталось
(добавлены 091–093). Система — выдача музейных экспонатов на выставки: MySQL +
Redis (KV и очередь) + S3 + Keycloak + Mailpit + ClickHouse + мок Insurer;
Node Api (дверь, SQL, снапшоты, письма), Go Conservator (потребитель:
доступность, лимиты хрупких, климат короба, KV.Claim), Python Actuary
(потребитель: io.remote, премия/налог, CSV-полис, io.olapAppend), Node job
finalizeLoan (fence, InsurancePolicy, счётчики, письмо). `check` 0 ошибок
(11 W012), `smoke.sh` PASS: 3 экспоната, 4 заявки (2 insured: 242400 и
88680 центов; 2 rejected: fragile_too_long, climate_out_of_range), 2 полиса,
331080 центов, 4 LoanMetric, 2 вызова Insurer. Новых пробелов Arcod нет.

### Контроль фидбека (102)

| Пункт README «Чего не хватило» | Issue |
|---|---|
| Раздел не заводился: пробелов, мешавших сборке и прогону, не выявлено | — |


## Прогон 18.12.2026 — 103-rail-freight

Перепроверка закрытых: `gh issue list --state all` — после проверки перед 101
(последний закрытый #133, 16.12 19:08 UTC, проверен 17.12) новых закрытых
issue нет; чистый worktree не поднимался. Открытых issue 8 (#151–#158):
#152 (брокеры) и #158 (паритет Go/Python) — стратегические, пример их не
блокируют.

Идея 092 (rail freight) взята из IDEAS как первая `todo`. Система — ж/д
отправка: MySQL + Redis (KV и очередь) + S3 + Keycloak + Mailpit +
ClickHouse + мок RailCarrier; Node Api (дверь, SQL, снапшоты, письма),
Go Allocator (потребитель: лимиты маршрута, тип/число вагонов, тонны,
KV.Claim вагонов по дате с release при нехватке), Python CarrierDesk
(потребитель: io.remote, провоз/надбавка/НДС, CSV-накладная,
io.olapAppend), Node job issueInvoice (fence, Invoice, счётчики маршрута и
вагонов, письмо). `check` 0 ошибок (13 W012), `smoke.sh` PASS: 3 маршрута
(2 активных), 8 вагонов, 5 заявок (2 invoiced: 419328 и 684288 центов;
3 rejected: weight_limit, not_enough_wagons, wagon_type_not_allowed),
2 счёта, 1103616 центов, 5 ShipmentMetric, 2 вызова RailCarrier. Новых
пробелов Arcod нет; L4 с тем же вагоном на другую дату не блокируется —
это ожидаемая семантика клейма по дате, не баг.

### Контроль фидбека (103)

| Пункт README «Чего не хватило» | Issue |
|---|---|
| Раздел не заводился: пробелов, мешавших сборке и прогону, не выявлено | — |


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
| [#133](https://github.com/chubakur/arcod/issues/133) | check: A141 блокирует сборку модуля, чей второй sql-сервис уже работал (082) | 082, `check` → 5 A141 | open | 09.12.2026 |
| [#134](https://github.com/chubakur/arcod/issues/134) | http: `bytes`-параметр это base64-текст, `max` считает закодированную длину | 084, `uploadEvidence` 2mb | fixed (закрыт 09.12, B286: отказ с числом, min, `x-arcod-unit`; base64-посылка не подтвердилась) | 09.12.2026 |
| [#135](https://github.com/chubakur/arcod/issues/135) | kv: `io.claim` пишет raw-ключ, `io.del` — `msg:`; claim нельзя отпустить, отказ держит станцию весь TTL | 085, denied start → valid start = 409 | fixed (закрыт 09.12, 6d2107d: `claim` и `del` согласованы) | 09.12.2026 |
| [#136](https://github.com/chubakur/arcod/issues/136) | docs: Go `io.QueuePublish` показан как statement, но возвращает `(id, error)` — сборка падает | 085, `build --impl` | fixed (закрыт 09.12, ab147a2: README `io.QueuePublish` с двумя значениями, test/docs-go-signatures) | 09.12.2026 |
| [#137](https://github.com/chubakur/arcod/issues/137) | olap: `bool` в `where` уходит как JSON `true`, ClickHouse отвергает параметр `UInt8` — чтение 503 | 086, `where { serious: true }`; минимальный olap-спек | fixed (проверено 11.12, 2bbf35f: count по `serious: true` = 1) | 11.12.2026 |
| [#138](https://github.com/chubakur/arcod/issues/138) | python: job с одним параметром получает `{param: value}`, Node — голое значение | 086, `checkDiary`; Go+Python джобы на одном Redis | fixed (проверено 11.12, 2bbf35f: оба читают `input["p"]` = alpha) | 11.12.2026 |
| [#139](https://github.com/chubakur/arcod/issues/139) | mail: `to` — один адрес, cc/bcc нет, список через запятую — 400 | 086, письма спонсору и DSMB | fixed (проверено 15.12, 7b98fa7: to-список + cc в одном письме Mailpit) | 15.12.2026 |
| [#140](https://github.com/chubakur/arcod/issues/140) | queue: у топика нет типа — поле payload, не объявленное в job-параметрах, теряется, тело берёт default и ack-ает сообщение молча | 087, `aggregate` без `readingId`: окно не закрылось, ни лога, ни dead-letter; 088, W057 + строка консьюмера | fixed (проверено 11.12, 2bbf35f: W057 на обе публикации, лог у Go и Python) | 11.12.2026 |
| [#141](https://github.com/chubakur/arcod/issues/141) | kit parity: `io.messageId` в Node-job, у Go/Python идентичности доставки нет — дубль #142 | 087, `readingId` пришлось нести в payload | closed, дубль #142 | 10.12.2026 |
| [#142](https://github.com/chubakur/arcod/issues/142) | kit parity: `io.messageId` есть только в Node — Go/Python-консьюмер не видит идентичность доставки | 087, идемпотентность окна через `KV.Claim` по полю payload; 088, Go+Python | fixed (проверено 11.12, 2bbf35f: `MessageID()`/`message_id` = id сообщения) | 11.12.2026 |
| [#143](https://github.com/chubakur/arcod/issues/143) | python: `io.remote` из джоба на холодном старте — `Errno 101`/`-2`, Node и `exec` в том же контейнере получают 200 | 088, `Customs.screen` | fixed (проверено 15.12: живой 088 job 152850681911 PASS, `io.remote` 200 на холодном старте) | 11.12.2026 |
| [#144](https://github.com/chubakur/arcod/issues/144) | compose: нельзя объявить дополнительный контейнер (мок внешней системы) | 088, `mocks/customs.mjs` | fixed (проверено 14.12, 98ba706: override переживает build, второй `-f`; живой 090 — мок `society:9096`); авторская часть — #147 | 14.12.2026 |
| [#145](https://github.com/chubakur/arcod/issues/145) | go: сервис не может нести auth/roles — турникет обязан быть публичным, роль не проверить | 089, Turnstile + uses auth/roles → A134/A133 | fixed (проверено 15.12, 7b98fa7: `check` 0 ошибок, в main.go `HasRole`) | 15.12.2026 |
| [#146](https://github.com/chubakur/arcod/issues/146) | impl: arcod impl пишет только Node-тела, для Go/Python нет заглушек по контракту | 089, impl/TicketMill/issueTicket.py, impl/Turnstile/scan.go | fixed (проверено 14.12, 98ba706: go — `skipped`, node/python планируются, прогон не рвётся) | 14.12.2026 |
| [#147](https://github.com/chubakur/arcod/issues/147) | build: `compose.override.yml` в корне модуля не подхватывается — копировать в `.arcod/build` руками | 090, `smoke.sh` + `compose.override.yml` | fixed (проверено 15.12, 7b98fa7: build копирует override сам; 093 без ручного cp) | 15.12.2026 |
| [#148](https://github.com/chubakur/arcod/issues/148) | go: `encoding/csv` нет в allowlist — CSV-валидатор разбирает строки `strings.Split` | 090, `impl/UsageGuard/validate.go` | fixed (проверено 15.12, 7b98fa7: ops.go получает `encoding/csv`) | 15.12.2026 |
| [#149](https://github.com/chubakur/arcod/issues/149) | go: тело операции требует третьего аргумента `actor`, check/build молчат | 091, тела Guard | fixed (проверено 15.12, 7b98fa7: A145 на 2 аргумента, build отказывает) | 15.12.2026 |
| [#150](https://github.com/chubakur/arcod/issues/150) | python: в ките нет OLAP — консьюмер не может писать метрики в ClickHouse (A115) | 094, `ClusterStudy` + `uses analytics: olap` | fixed (проверено 15.12, 2450239: Python OLAP-адаптер, test/python-olap + python-olap-live) | 15.12.2026 |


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

## Прогон 10.12.2026 — 086-clinical-trials

Перепроверка закрытых: после прогона 085 закрылись #125, #128, #134, #135,
#136. Чистый worktree `origin/main` = `bd5f04b`, сборка
`node /tmp/arcod-verify/bin/arcod.mjs`. Все пять — «не воспроизводится»:

* #125 — `geometry` и `where { boundary: { contains: "POINT (0.5 0.5)" } }`:
  1 строка внутри полигона, 0 снаружи; битая геометрия — 400 с полем.
* #128 — Python `from io import StringIO` + `csv.writer` собрал CSV с
  кавычками; обходной `_Sink` не нужен.
* #134 — `bytes(max: 2mb)`: 1 677 721 байт → 200, 2 202 009 → 400
  `at most 2097152 bytes`; base64 в пути нет, потолка 3/4 нет.
* #135 — `claim → release → claim` = `true/true/true` до истечения TTL.
* #136 — README показывает `ok, err := io.QueuePublish(...)`; Go-тело 086 с
  этой формой собралось в образе.

086-clinical-trials — **PASS**: 3 рантайма (Node Api, Go Randomizer, Python
Statistician), 6 внешних систем (postgres, redis queue+kv, s3, keycloak,
mailpit, clickhouse), 6 job'ов. Сценарий: спонсор открывает протокол на два
плеча и два сайта, расписания блоков запечатаны в S3 → сайт включает четырёх
субъектов, Go тянет слот атомарным INCR и отдаёт только kit (P,D,D,P видно
лишь через DSMB) → слепой вид без `arm`, сайту 403 на unblind, дубль кода 409
→ Python принимает дневник дня 1 и флагует день 99 → AE grade 2 записан,
grade 4 серьёзный и письма спонсору и DSMB → ClickHouse: 4/2/2, дневники 2,
AE 2/1 → Python собирает DSMB CSV из снимка, отчёт ready, письмо дошло.
`check` 0 ошибок, smoke PASS.

Пробелы:

* **#137** — `where { serious: true }` в `io.olapSelect` уходит как `p2=true`,
  ClickHouse отвергает `UInt8` (`Code: 457`), операция отвечает 503;
  обход — `grade >= 3`.
* **#138** — Python job с одним параметром получает `{param: value}`, Node —
  голое значение; перенесённое тело падает в рантайме, `check` молчит.
* **#139** — `mail.to` — один адрес, cc/bcc нет, список через запятую — 400;
  уведомление спонсору и DSMB — два отдельных письма.

### README «Чего не хватило» → issue

| Пункт README | Issue |
|---|---|
| OLAP: `bool` в `where` уходит как `true`, ClickHouse `UInt8` отвергает параметр, чтение — 503 | #137 (новый) |
| Python: job с одним параметром получает `{param: value}`, Node — значение | #138 (новый) |
| Mail: `to` — один адрес, cc/bcc и список адресатов не поддержаны | #139 (новый) |

## Прогон 10.12.2026 — 087-vpp-dispatch

Перепроверка закрытых: после прогона 086 (10.12, worktree `origin/main` = `bd5f04b`)
новых закрытий нет. Последний `closedAt` в трекере — 09.12 22:19 (#125), он уже
проверен на чистом состоянии в прогоне 086; #128, #134–#136 закрыты тем же вечером
и тоже проверены. Чистый worktree не поднимался — перепроверять нечего.

087-vpp-dispatch — **PASS**: 3 рантайма (Node Api, Go Tracker, Python Settler),
7 внешних систем (postgres, redis queue+kv+stream, s3, keycloak, mailpit,
clickhouse, мок оператора сети), 4 job. Сценарий: оператор заводит площадку с
запечатанным суточным планом в S3 и одноразовым ключом счётчика (в строке —
sha256), открывает окно часа 3 (план 5 кВт), счётчик присылает 1000+1500+500 Вт·ч,
Go складывает их в один сырой счётчик Redis, замораживает снимок в S3, пишет
`TelemetryHour` в ClickHouse и закрывает окно, Python считает небаланс −2000 Вт·ч,
берёт 2 кВт·ч × 20 ¢ × 1.5 = 60 ¢, вызывает мок оператора сети (GRID-0001), кладёт
CSV в S3, Node проводит расчёт, пишет письмо и живой борд. Диспетчерская команда
уходит в очередь, чужой ключ площадки получает 404 на ack, неотвеченная команда
истекает по отложенному сообщению, операторский websocket получает событие,
`GET /v1/board` читает строку Go из ClickHouse. `check` 0 ошибок, smoke PASS.

Пробелы:

* **#140** — у очереди нет типа: поле payload, которое job не объявил
  параметром, теряется; тело берёт default и ack-ает сообщение. В прогоне Go-джоб
  без `readingId` молча проглотил три чтения — окно не закрылось, ни лога, ни
  dead-letter, `check` чист. Обход: `readingId` объявлен в job.
* **#142** — `io.messageId` есть только в Node-job; Go и Python идентичность
  доставки не видят, поэтому идемпотентность окна держится на поле payload,
  которое пишет Node (`#141` — дубль, созданный GitHub на 504, закрыт).

### README «Чего не хватило» → issue

| Пункт README | Issue |
|---|---|
| Queue: у топика нет типа — необъявленное поле payload теряется, тело ack-ает сообщение молча | #140 (новый) |
| Kit parity: `io.messageId` только в Node — Go/Python не видят идентичность доставки | #142 (новый; #141 — дубль) |

## Прогон 11.12.2026 — 088-container-terminal

Перепроверка закрытых: после прогона 087 закрылись #126 (10.12, 22:11), #137 и
#138 (10.12, 19:08), #140 (19:16), #142 (19:47). Чистый worktree
`origin/main` = `2bbf35f`, сборка `node /tmp/arcod-verify/bin/arcod.mjs`,
глобальный npm link не трогался. Все пять — «не воспроизводится»:

* #126 — `examples/telehealth` (три файла, два `include`): `check` чист,
  `build --impl` собрал Node, Go и Python.
* #137 — минимальный olap-спек: `where { serious: true }` → `{"n":1}`, 200;
  ClickHouse параметр `UInt8` принял.
* #138 — Python `pyTake(p)` и Go `goTake(p)` на одном Redis: оба тела читают
  `input["p"]` и получают `alpha`, голого значения нет.
* #140 — публикация `{p, undeclared}`: `check` даёт W057 на Go- и Python-топик,
  оба консьюмера пишут одну строку «payload carries undeclared…»; молчаливого
  ack нет.
* #142 — `io.MessageID()` (Go) и `io.message_id` (Python) вернули id доставки.

088-container-terminal — **PASS**: 3 рантайма (Node Gate, Go Yard, Python
Customs), 7 внешних систем (postgres, redis queue+kv, s3, keycloak, mailpit,
clickhouse, мок таможни), 2 консьюмера + поток `gate_in → yard_placed →
customs_requested → customs_decided`; `check` 0 ошибок, `smoke.sh` PASS.
Сценарий: 40-футовый бокс 26 т → блок B, кран `crane-B-1`, квитанция
`22500 + 18000 = 40500`, письмо; бокс `TGHU…` шлюз не пропустил — `hold` без
счёта; пульт `2/2/1/2/40500`.

Пробелы:

* **#143** — Python-джоб не смог вызвать внешний сервис на холодном старте:
  4 попытки `Errno 101` (мок на хосте), один прогон `Errno -2` (мок
  контейнером в сети проекта); из `exec` в том же контейнере и `io.remote`
  из Node — 200. Обход: вызов шлюза в операции двери, Python — манифест,
  пошлина, CSV.
* **#144** — сгенерированный compose нельзя расширить своим контейнером; мок
  живёт отдельным процессом на хосте и ходит через
  `host.docker.internal`.

### README «Чего не хватило» → issue

| Пункт README | Issue |
|---|---|
| Python-джоб `io.remote` на холодном старте — `Errno 101`/`-2` при рабочем Node и `exec` | #143 (новый) |
| Compose: нет способа объявить дополнительный контейнер-мок | #144 (новый) |

## Прогон 11.12.2026 — 089-ticketing

Перепроверка закрытых: после прогона 088 (11.12, 08:46) новых закрытий нет —
самый поздний closedAt остаётся 10.12 22:11 (#126), он уже проверен в
прошлом прогоне. Перепроверять нечего.

089-ticketing — **PASS**: 3 рантайма (Node EventDesk, Python TicketMill,
Go Turnstile), 7 внешних систем (postgres, redis queue+kv, s3, keycloak,
mailpit, clickhouse, мок платёжного шлюза), 2 консьюмера
(ticket_issued → ticket_ready), hold места через io.claim + io.set.
check — 0 ошибок (12 W012 без examples), smoke.sh — PASS. Сценарий:
show на 3 места → hold A1 → второй покупатель 409 → гонка за A3 даёт ровно
один 201 → оплата 5000, билет в S3, письмо → Go-скан 200, повтор 409 →
отказ карты 402 сохраняет hold → повтор с card-ok проходит → борд
1/3/2/2/2/2/10000.

Пробелы:

* **#145** — Go-сервис не может объявить auth/roles (A134/A133), поэтому
  турникет — public op, единственный секрет — ключ объекта в QR.
* **#146** — arcod impl генерирует только Node-тела; Python и Go написаны
  руками, компилятор проверяет лишь наличие файла, не сигнатуру.
* #143 — платёжный вызов оставлен в Node из-за холодного старта io.remote
  в Python-джобе (подтверждено комментарием).
* #118 — вход держится на claim до olapAppend, а не на идемпотентности
  append (подтверждено комментарием).

### README «Чего не хватило» → issue

| Пункт README | Issue |
|---|---|
| Go-сервис не может нести auth/roles | #145 (новый) |
| arcod impl генерирует только Node-тела | #146 (новый) |
| Python-джоб io.remote на холодном старте | #143 (существующий, комментарий) |
| olapAppend без ключа идемпотентности | #118 (существующий, комментарий) |


## Прогон 14.12.2026 — 090-royalty-clearing

Перепроверка закрытых: после прогона 089 (11.12, 08:46 MSK) закрылись #144
(11.12 19:41), #146 (19:47) и #115 (20:16). Чистый worktree
`origin/main` = `98ba706`, сборка `node /tmp/arcod-verify/bin/arcod.mjs`,
глобальный npm link не трогался. Все три — «не воспроизводится»:

* #115 — минимальный спек `ingest(sourceId: string, content: bytes(max: 1mb))`:
  `maxBody: 1048576`, `BODY_LIMITS.ingest`; тело 173 336 байт → 202, 1.6 МБ →
  400 `content must be at most 1048576 bytes`.
* #144 — оверрайд пережил два `build --impl`; `arcod run --down` с фейковым
  docker дал argv `-f base -f override`; живой 090 поднял мок `society`
  контейнером, Node получил `PRO-2026-11-1` с `http://society:9096`.
* #146 — `impl --dry-run --json 089`: 12 задач, 2 go со
  `skipped: go body is hand-written`, 9 node + 1 python в плане; модуль не
  обрывается. Exit 1 в dry-run — «prompt not sent», не язык.

090-royalty-clearing — **PASS**: 3 рантайма (Node Api, Go UsageGuard,
Python Settler), 7 внешних систем (postgres, redis queue+kv, s3, keycloak,
mailpit, clickhouse, мок общества в compose-контейнере), 2 консьюмера
(usage_uploaded → usage_validated → settlement_ready). Сценарий: два
произведения (60/40 и 50/50), CSV на 3 строки с одним неизвестным ISRC →
Go-манифест (3 строки, 2 совпало, 1 unmatched), Python делит 36 000 ¢ на три
выписки (14 400 / 6 000 / 15 600), Node пишет строки, шлёт три письма,
отчитывается обществу на 36 000 и пишет 3 метрики в ClickHouse; битый ISRC →
`usage_rejected`, партия rejected, письмо дистрибьютору. `check` 0 ошибок
(10 W012), smoke PASS на чистом компиляторе.

Пробелы:

* **#147** — `compose.override.yml` в корне модуля не копируется в
  `.arcod/build`; smoke делает `cp` руками. #144 закрыл merge и `-f`, но не
  авторский путь.
* **#148** — в Go allowlist нет `encoding/csv`; CSV разбирается
  `strings.Split`, кавычки и запятые в полях не поддержаны.
* #143 — Python-джоб не вызывает внешний сервис (холодный старт), поэтому
  отчёт обществу делает Node (комментарий в issue).
* #139 — `mail.to` один адрес, три выписки — три письма (комментарий).
* #146 — Go-тела по-прежнему руками (`skipped`), сигнатуру помним сами.

### README «Чего не хватило» → issue

| Пункт README | Issue |
|---|---|
| Go: `encoding/csv` нет в allowlist — CSV разбирается `strings.Split` | #148 (новый) |
| Compose: корневой `compose.override.yml` не подхватывается | #147 (новый) |
| Python-джоб и `io.remote` на холодном старте — отчёт общества в Node | #143 (существующий, комментарий) |
| Mail: один адресат — три отдельных письма | #139 (существующий, комментарий) |
| Go-тела не генерируются, `impl` только помечает `skipped` | #146 (существующий, комментарий) |


## Прогон 14.12.2026 (второй) — 091-rf-spectrum-auction

Перепроверка закрытых: после прогона 090 (14.12) закрылись #110 и #133
(14.12 09:57 UTC). Чистый worktree `origin/main` = `ead3c6d`, сборка через
`node /tmp/arcod-verify/bin/arcod.mjs`, глобальный npm link не трогался.

* #110 — **fixed**: минимальный модуль Node Api (`sql`) + Python Desk
  (`sql(readOnly: true)`) с телами собрался, `changelog.json` — только
  `arcod_kv`, `row` (DTO `Ack` не таблица), у Python `MIGRATIONS = []`.
  Оба контейнера на одной базе: POST → 201, Python GET → 200 и видит строку.
  Комментарий оставлен.
* #133 — **regressed**: на `082-crew-rotation` `check` по-прежнему даёт 5
  ошибок A141; путь `sql(readOnly: true)` к 082 неприменим, Auditor пишет
  (`store.insert`, `store.update`) и получает A144. Комментарий с выводом,
  issue переоткрыт.

091-rf-spectrum-auction — **PASS**: 3 рантайма (Node Api, Go Guard, Python
Pricer), 7 внешних систем (postgres, redis queue, s3, keycloak, mailpit,
clickhouse, мок национального реестра в compose-контейнере), цепочка
`auction_close_requested → auction_checked → auction_priced`. Сценарий:
аукцион из трёх лотов, 4 заявки; Go отбрасывает заявку за 180000 на лот
470-476 из-за инкумбента NORD-1 475–477; Python: лот A — bid1 по резерву
100000, лот B — bid2 по второй цене 90000 (биды 120000 и 90000), лот C —
unsold; итог 2 лицензии, 190000 ¢, 2 метрики, 2 записи в реестре, 2 письма,
CSV из S3. `check` 0 ошибок (10 W012), `smoke.sh` PASS на чистом
компиляторе.

Пробелы:

* **#149** — Go-тело операции теперь должно принимать третьего аргумента
  `actor *arcodio.Actor`; `check`/build не ловят старую двухаргументную
  сигнатуру, Docker-сборка guard падает с `too many arguments in call`.
* #147 — корневой `compose.override.yml` не копируется в `.arcod/build`,
  smoke делает `cp` руками (подтверждено комментарием).
* #139 — один адресат в `mail.to`, два победителя — два письма
  (подтверждено комментарием).
* #118 — `analytics.append` без ключа идемпотентности, `finalizeAuction`
  защищён состоянием и `License`, но ретрай после append может дать дубль
  метрики (подтверждено комментарием).

### README «Чего не хватило» → issue

| Пункт README | Issue |
|---|---|
| Go: тело операции требует третьего аргумента `actor`, check/build молчат | #149 (новый) |
| Compose: корневой `compose.override.yml` не подхватывается | #147 (существующий, комментарий) |
| Mail: один адресат — два победителя = два письма | #139 (существующий, комментарий) |
| OLAP: append без ключа идемпотентности | #118 (существующий, комментарий) |

## Прогон 15.12.2026 — 093-insurance-claims

Перепроверка закрытых: после прогона 091 (14.12) закрылись #149, #148, #147,
#145, #139, #120. Чистый worktree `origin/main` = `7b98fa7`, сборка через
`node /tmp/arcod-verify/bin/arcod.mjs`, глобальный npm link не трогался.
Все шесть — «не воспроизводится»:

* #149 — тела Guard с прежней 2-аргументной сигнатурой: `check` даёт A145
  на оба тела, `build --impl` отказывает до Docker с тем же текстом.
* #148 — Go-тело с `csv.NewReader`: `check` 0 ошибок, `build --impl`
  успешен, в `.arcod/build/service/ops.go` появился `"encoding/csv"`.
* #147 — копия 091 без `.arcod`: после `build --impl` файл
  `.arcod/build/docker-compose.override.yml` уже на месте, ручной `cp` не нужен.
* #145 — Go Turnstile из 089 с `uses auth: identity`, `roles: scanner`,
  `auth op scan`: `check` 0 ошибок (A133/A134 нет), `build --impl` собрал
  `main.go` с `actor.HasRole(role)`.
* #139 — минимальный Node-сервис: `mailSend` с `to: [a,b]`, `cc: [c]` → POST
  200, в Mailpit одно письмо (count=1), To = a,b, Cc = c.
* #120 — job с `every: 300ms`: чистый процесс сам делает boot-tick
  (GET /v1/count через 2с = 7), после рестарта снова тикает (через 1.2с = 4).

093-insurance-claims — **PASS**: 3 рантайма (Node Api, Go Guard, Python
Reserver), 7 внешних систем (postgres, redis queue, s3, keycloak, mailpit,
clickhouse, мок ассистента/платежей в compose-контейнере), цепочка
`claim_filed → claim_screened → claim_reserved`. Сценарий: полис P-1001,
низкий риск 120000 ¢ с фото в S3 → Go score 0 `low` → Python резерв 95000 ¢,
2 рассрочки по 47500 ¢ + CSV → ассистент 1 вызов, платежи 2, письмо
`Claim P-1001 paid`, LossMetric; высокий риск 400000 ¢ `fire` + prior claim →
score 70 `high`, `investigation`, payable 0, без выплат, письмо `under
review`; борд: 1 полис, 2 требования, 2 платежа, 1 оплачено, резерв 470000 ¢,
выплачено 95000 ¢, 2 метрики. `check` 0 ошибок (12 W012), `smoke.sh` PASS.

Пробелы (подтверждены комментариями):

* #134 — `bytes`-параметр приходит base64-текстом, тело декодирует вручную,
  `max` считает длину base64; 093 `uploadEvidence`.
* #118 — `io.olapAppend` без ключа идемпотентности; ретрай после append и до
  update Claim даст дубль `LossMetric`.

### README «Чего не хватило» → issue

| Пункт README | Issue |
|---|---|
| `bytes`-параметр — base64-текст, `max` по длине base64; декодирование вручную | #134 (существующий, подтверждён комментарием) |
| OLAP `append` без ключа идемпотентности — дубль `LossMetric` | #118 (существующий, подтверждён комментарием) |

## Прогон 15.12.2026 (второй) — 094-grid-interconnection

Перепроверка закрытых: после прогона 093 (15.12, `7b98fa7`) новых закрытых
issue в chubakur/arcod нет — последние шесть (#149, #148, #147, #145, #139,
#120) закрыты 08:32Z и уже проверены на чистом worktree в 093. Открытые до
прогона: #109, #118, #133, #143; добавлен #150. `origin/main` остался
`7b98fa7`, `pull --ff-only` — already up to date.

094-grid-interconnection — **PASS**: 3 рантайма (Node Api, Go CapacityChecker,
Python ClusterStudy), 7 внешних систем (postgres, redis queue, s3, keycloak,
mailpit, clickhouse, ISO-мок в compose-контейнере). Цепочка
`application_queued → capacity_checked → (rejected | capacity_ok) → cluster_ready
→ study_done → approved`. Сценарий: 3 фидера (F-NORTH-1 40/35, F-NORTH-2
30/20, F-SOUTH-1 35 кВ 20/5); 4 МВт solar на F1 → `capacity_ok` (headroom 5);
3 МВт wind на F2 → `capacity_ok` (headroom 10); 3 МВт gas на F1 при занятых
4 МВт → `rejected`, `insufficient_headroom`, headroom 1, письмо; 2 МВт wind
на F3 (35 кВ) → `rejected`, `voltage_below_wind_requirement`, второе письмо.
Кластер North: 2 участника, 7 МВт, стоимость 380000 ¢; Python делит 217143 ¢
(4 МВт, 5714 б.п.) и 162857 ¢ (3 МВт, 4285 б.п.), CSV в S3; ISO-мок вызван
один раз, 2 письма `Interconnection approved`, борд: 3/4/1, 2 approved,
2 rejected, 7 МВт, 380000 ¢, 1 метрика ClickHouse. `check` 0 ошибок
(12 предупреждений), `smoke.sh` PASS на чистом компиляторе `7b98fa7`.

Пробел:

* **#150 (новый)** — `ClusterStudy` на `language: python` с
  `uses analytics: olap` получает A115 «the Python kit does not carry uses
  analytics: olap yet»; в сгенерированном `arcodio.py` нет `io.olapAppend`.
  Обход: метрику `GridMetric` пишет Node-job `finalizeStudy` после
  `study_done`.

### README «Чего не хватило» → issue

| Пункт README | Issue |
|---|---|
| Python-кит не несёт OLAP: `uses analytics: olap` → A115, нет `io.olapAppend` | #150 (новый) |

## Прогон 15.12.2026 (третий) — 095-rtb-antifraud

Проверка на компиляторе `7b98fa7` (локальный `/opt/homebrew/bin/arcod`,
совпадает с `origin/main`). Перепроверка закрытых не запускалась: новых
закрытых issue после прогона 094 нет.

095-rtb-antifraud — **PASS**: 3 рантайма (Node Api, Go Bidder, Python
Antifraud), 6 внешних систем (postgres, redis kv+queue, clickhouse, s3,
keycloak, mailpit). Сценарий: 2 рекламодателя, 3 кампании; Go Bidder читает
снимки из Redis и проводит Vickrey-аукцион: 3 победы C1 по второй цене 160,
4-й аукцион с ценой, ограниченной остатком бюджета (20), затем C2 по floor
100; u-behave: 4 показа и 3 клика (третий — `behavior_anomaly`); четвёртый
показ C2 на 100 ¢ отклонён по балансу (`declined`). Python Antifraud:
`fast_click` (100 мс), `suspicious_ua` (curl/8.0), `behavior_anomaly`,
`ip_farm` (третий event с 10.0.0.9) — 4 fraud-alert письма и 1 Low budget;
Redis pace: C1 500, C2 400, C3 60; ClickHouse: C1 3/0/480/3 eCPM 160000,
C2 4/2/300/2 CTR 0.5 eCPM 75000, C3 2/0/40/2 eCPM 20000; борд до закрытия
2/3/15/11/4, 780 settled, 40 reserved, 100 declined, 11 метрик; closeDay
только admin, повтор 409, акт 9/2/4/15, 820 settled, 100 declined, digest и
HMAC-подпись, CSV из S3; после закрытия 0 reserved, акт 1, балансы ann 480 /
ben 50. `check` 0 ошибок (17 W012), `smoke.sh` PASS.

Новых issue нет:

* **Go-счётчики** — чтение `rtb:spent:<id>:<day>` пришлось делать
  `io.KV.Counter` (или `GetRaw`), а не `KV.Get`: `Get` живёт в
  `msg:`-пространстве записей, `Incr` пишет сырой ключ. Это ровно
  закрытое поведение #90 (B199, `GetRaw`/`Counter`), не регресс и не новый
  баг; в README 095 отмечено.
* **#150** (Python без OLAP) остаётся открытым и обойдён: `AdMetric` в
  ClickHouse пишет Node-job `settleEvent`; `uses analytics: olap` у
  Python-сервиса не объявлялся.

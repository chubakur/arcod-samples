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
| [#76](https://github.com/chubakur/arcod/issues/76) | go: job-консьюмер не читает blob/sql — импорт несёт весь CSV через очередь | 058, `impl/Segmenter/segment.go` | **regressed**, переоткрыт: Go `BlobGet` без префикса `objects/`, который пишет Node (061) | 01.12.2026 |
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
| [#88](https://github.com/chubakur/arcod/issues/88) | python: в ките нет blob — Python-джоб не может прочитать объект S3, только сообщение очереди | 064, `Normalizer` на `uses files: blob` → A115 | open | 01.12.2026 |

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
Закрыты после прошлой проверки два issue, оба с воспроизведением:

- **#47** (POST всегда 201) — **fixed**. Копия 037 с "status: 200" на cancel:
  check чист, "curl -o /dev/null -w %{http_code}" на "POST /v1/runs/:id/cancel"
  вернул 200.
- **#49** (dead letter только читается) — **fixed**. Минимальная спека kv+queue:
  job падает, запись появляется в "/v1/dead", "io.queueDeadDrop(topic, payload)"
  вернул true и список опустел. Нюанс: payload надо передавать тем же объектом
  (сравнение идёт по JSON.stringify), строка не подходит.

039-iot-telemetry (устройства, правила, алерты, pager, отчёт в S3, dead letter):
4 внешние системы (mysql, redis, s3, внешний HTTP pager), 2 фоновых джоба,
smoke → PASS. Пробелы, подтверждённые на этом примере:

- **#30** — "uses readings: queue" + "bind ... rabbitmq" теперь падает уже в
  check с "A083 provider rabbitmq cannot serve queue at runtime" (раньше брокер
  поднимался и рантайм его игнорировал). Пример вынужденно на Redis.
- **#26** — olap/stream по-прежнему без адаптера: история показаний в MySQL,
  отчёт собирает джоб.
- **#12** — нет отложенных сообщений: эскалация «алерт висит N минут» не
  реализована.
- Вызов внешнего сервиса из impl — только "io.remote('Pager','notify', payload)"
  → "{ status, body }". Вариант "io.Pager.notify(...)" молча ничего не сделал
  (алерт создан, notifiedAt пуст, ошибки в логах нет); ни README, ни LSP этого
  не подсказывают, пришлось подсмотреть 011. Отдельный issue не заводил —
  сначала надо проверить, должно ли это падать.
- **#39** — impl склеиваются в один модуль: две константы OPS дали
  "duplicate top-level name", обошли префиксами.

## Перепроверка 25.11.2026 (перед 040) и новые пробелы

Чистое состояние: worktree "origin/main" = 0a77141 (свежий после 6b5e477), без
".arcod", без контейнеров, сборка через "node /tmp/arcod-verify/bin/arcod.mjs"
(глобальный npm link не трогали). Закрыты после прошлой проверки два issue, оба
подтверждены:

- **#42** (endpoint localhost → host.docker.internal) — **fixed**. Минимальная
  спека без хранилищ: "bind Mailer -> endpoint(url: \"http://localhost:9097\")",
  мок на хосте. В compose "MAILER_URL=http://host.docker.internal:9097" плюс
  "extra_hosts: host-gateway"; "POST /v1/ping" вернул 200, мок записал вызов.
- **#44** (hash: bind local, io.hash нет) — **fixed**. "use capability
  arcod.std.hash", "bind sig -> local": "io.hash"/"io.verify" в рантайме есть,
  ответ "{"hash":"scrypt$…","ok":true}" с кодом 201.

"#45" закрыт как дубликат "#32" ещё 24.11 — проверки не требует. "#47" и "#49"
проверены 24.11 (6b5e477), в таблице поправлены на fixed.

Новые пробелы из 040-feature-store:

- **#52** — kv-алиас в impl: "cache.get/cache.set" не имеют одноимённых
  "io.get/io.set"; есть только "io.load/io.save" с конвертом "{ b, h }" и
  жёстким префиксом "msg:". Первая версия "online" читала "rec.value" и
  отдавала 404 при живом значении.
- **#53** — ответ файлом: op с "files.get" возвращает запись "{ key, content }"
  и "application/json"; CSV приходится разворачивать на клиенте. Тот же обход
  в 039 ("reportFile").
- **#26** (open) — olap: clickhouse-провайдер объявлен, адаптера нет; офлайн-
  аналитика в 040 — S3 + "io.find" по строкам.
- **#37** (fixed) — объясняет, почему онлайн-слой 040 живёт в "arcod_kv":
  A094 не даёт "bind cache -> redis" при sql-хранилище.
- A094 сам по себе читается тяжело: "bind cache -> redis" при "uses store: sql"
  — ошибка check, а совет в hint («drop this bind») означает «kv будет в SQL».
  Для feature store это ограничение архитектурное: онлайн-нагрузка и метаданные
  делят одну БД; в README 040 это названо прямо.


## Перепроверка 25.11.2026 (перед 041) и новые пробелы

Чистое состояние: worktree `origin/main` = 0a77141, без `.arcod`, без
контейнеров, сборка через `node /tmp/arcod-verify/bin/arcod.mjs` (глобальный
npm link не трогали). Новых закрытых issue после проверки перед 040 нет: все
закрытые (#1–#3, #5–#14, #42–#49) имеют `closedAt` не позже 24.11.2026
11:22Z и уже перепроверены 25.11.2026. Перепроверка не потребовалась.

Новые пробелы 041:

- **#54** — повторная вставка с тем же `unique`-именем не отвечает и вешает
  `/healthz`; обход — предварительный `io.find`. Это блокировало бы любую
  модель с честным 409.
- **A094 / #37** — `kv`-alias при `uses store: sql` нельзя привязать к Redis:
  кэш уходит в `arcod_kv` внутри Postgres. В 041 Redis остаётся только
  очередью, кэш зон/геокода — в SQL; в README это названо прямо.
- Геотипа нет: полигон — строка, point-in-polygon и площадь считаются вручную
  (`impl/quote.mjs`). Отдельный issue не заводил: это ожидаемое ограничение
  языка, а не регрессия.

## Перепроверка 26.11.2026 (перед 042) и новые пробелы

Чистое состояние: worktree `origin/main` = bbd0a2b, без `.arcod`, без
контейнеров, сборка через `node /tmp/arcod-verify/bin/arcod.mjs` (глобальный
npm link не трогали). После прошлой проверки закрыт один issue:

- **#54** (duplicate insert вешает сервис) — **fixed**. Минимальная спека
  `sql(ttl) + rules { unique Widget.name }`, `impl/create.mjs` вставляет без
  предварительного `find`: первый POST → 201, второй → **409 Conflict**,
  `/healthz` отвечает и до, и после, следующий POST с другим именем → 201.
  Закрыто в `ab37d88` («a statement error no longer kills the only postgres
  socket»). Комментарий с выводом: #54.

042-recommendation-feed (postgres + redis + s3, два консьюмера) дал два
новых пробела:

- **#55** — упавший консьюмер не пишет в лог ничего: сообщение уходит в
  `arcod:q:<topic>:dead` с `lastError`, но найти это можно только руками.
  Проверено отдельным пробником: job с `throw`, в логе сервиса — только старт
  и миграции.
- **#56** — успешный POST всегда отвечает объявленным 201: идемпотентная
  досылка события возвращает ту же строку, но не может ответить 200.

Старые пробелы, которые снова всплыли (без новых issue):

- **#52** — `io.save(key, {...})` без конверта `{b,h}` молча пишет
  `{"h":null}`; пойман только запросом в `arcod_kv`.
- **#37** — при `store: sql` kv-алиас живёт в `arcod_kv`: `bind pointer ->
  redis` отклоняется на `check` (A094).
- **#10** — нет атомарного счётчика: признаки пар хранятся по-пользовательски
  (`Touch`) и суммируются при сборке снапшота.

Итог: 042 собран, `smoke.sh` → PASS (каталог, идемпотентный ingest, два
консьюмера, снапшот в S3, co-occurrence лента, холодная популярность).

## Перепроверка 27.11.2026 (перед 045) и новые пробелы

Чистое состояние: worktree `origin/main` = 8216371, без `.arcod` и контейнеров,
сборка через `node /tmp/arcod-verify/bin/arcod.mjs` (глобальный npm link не
трогали). После прошлой проверки закрыты два issue:

- **#41** (несколько service в одном модуле) — **fixed**. `Store` + `Cache` в
  одном `main.arc`: в compose два сервиса (`service` 8094, `service-cache`
  8095), у второго свой образ и миграции; `GET /v1/requests/a1` → 200 и
  `GET /v1/cache/k1` → 200 в одном прогоне.
- **#55** (упавший консьюмер молчит) — **fixed**. `job boom` с `retry: 1`
  пишет `attempt 1/2 failed: probe: consumer exploded, requeued` и
  `attempt 2/2 failed: ... moved to dead letter`; payload в dead-letter тот же.

Новые пробелы, найденные на 045-meeting-scheduler:

- **#59** — job с параметром, вернувший `undefined`, считается упавшим
  (`consumer returned no result for its input`): работа уже сделана, но
  сообщение ретраится и уходит в DLQ. Оба консьюмера примера сначала так и
  попали в dead-letter; обошли возвратом объекта.
- **#60** — исходящего HTTP нет: `mail` убран (#33), `allow net` ничего не
  разрешает, `fetch(` безусловно режется sandbox'ом. Приглашение остаётся
  `.ics` в S3, пример — partial.

Итог: 045 собран, `smoke.sh` → PASS (слоты в двух зонах, 409 на точное и
частичное пересечение, идемпотентный консьюмер, `.ics` в S3, dispatch
напоминаний, освобождение слота после отмены, нет dead-letter).


## Перепроверка 27.11.2026 (перед 046) и новые пробелы

Чистое состояние: worktree `origin/main` = 8216371, без `.arcod` и контейнеров,
сборка через `node /tmp/arcod-verify/bin/arcod.mjs`.

Закрытых issue после прошлой проверки нет: последние закрытия — #41
(26.11 21:06) и #55 (26.11 19:05), обе уже проверены 27.11 на 8216371 и стоят
`fixed`. Повторно ничего не открывал.

Новое:

* **#61** — у эффекта `events.dead` рабочий метод `io.queueDead`, а `io.dead`
  падает 500. В 046 первый вариант `GET /v1/dead` отдавал Internal.
* **#10** (open) — добавил комментарий: `io.takeIf` нельзя использовать как
  set-if-absent, поэтому lock «одна waiting-заявка» сделан строкой `QueueLock`
  с `unique playerId`.

Итог: 046 собран, `smoke.sh` → PASS (подбор консьюмером и баланс команд,
ready-check 3/4 → live, websocket `finished`, нулевая сумма Elo, 409 на
повторный результат, снимок в S3, sweep возвращает четырёх, нет dead-letter).

## 047-incident-response — пробелы (27.11.2026)

Новый пример: дежурства, алерты с окном дедупа, ack/resolve, SLA-эскалация,
постмортем в S3, live-фид по websocket. Состояние — postgres, очередь — redis,
артефакты — s3, поток — websocket. Два консьюмера (notify, postmortemDoc).

- **A094 / #63.** Окно дедупа хотелось держать в `kv(ttl: 900s)`, но сервис
  с `sql`-store не может иметь kv-алиас: `check` падает на A094 (kv ушёл бы в
  таблицу `arcod_kv` основного стора). Дедуп перенесён в SQL (find +
  сравнение `openedAt`). SQL-сервис остаётся без TTL-кэша.
- **#60 (open).** Уведомления только websocket: ни письма, ни PagerDuty/Slack
  из op/job — `net` запрещён, `mail`-провайдера нет.
- **#12 (open).** Job не имеет cron-триггера (только `on: events.*`), Sweep
  вынесен в `POST /v1/sweep` и вызывается снаружи. #12 про `at/after`, не про
  повторяющийся запуск — отдельного issue не заводил, чтобы не дублировать.
- Проверки: `arcod check` — 0 ошибок / 12 W012 (нет примеров в контракте);
  `smoke.sh` → PASS: сервис и смена (409 на дубль/пересечение, 400 на
  обратный интервал), алерт назначает дежурного консьюмером, дедуп 2-го
  алерта, websocket `acknowledged`, идемпотентный ack, 409 после resolve,
  постмортем `.md` в S3 с таймлайном, sweep эскалирует один раз, статистика,
  пустой dead-letter.


## Перепроверка 27.11.2026 (перед 048)

Закрытых после прошлой проверки — один: **#57** (27.11, 10:07). Проверен на
чистом состоянии (`origin/main` = `5e12c16`, worktree без `.arcod` и
контейнеров, сборка через `node /tmp/arcod-verify/bin/arcod.mjs`): минимальный
модуль из тикета, 20 уникальных id, по два параллельных `POST` с одним id и
разными `v`. Во всех 20 случаях — ровно один `201` и один `409`, победившая
строка читается `GET /v1/rows/:id` → `200`, `500` и `25P02` нет. Комментарий
в issue, статус `fixed`.

Новое: **#64** — `auth op` без объявленного `error Unauthorized` проходит
`check`, но анонимный запрос получает 500 вместо 401.

## 048-support-desk — пробелы (27.11.2026)

Новый пример: мультитенантный help desk, вход через Keycloak, роли tenant-локальные
(owner/agent/requester), SLA из текста заявки, вложения в S3, JSONL-выгрузка,
аудит и уведомления. Состояние — postgres, очередь — redis, объекты — s3,
вход — keycloak. Три консьюмера: triage, notify, exportRun.

- **#64 (open, новый).** `auth op` без `errors: Unauthorized` проходит check,
  но аноним получает 500 (нет записи в `ERRORS`). Пришлось добавить
  `Unauthorized` и `on error Unauthorized` во все 19 auth-операций; после
  этого 401 корректен.
- **#48 (open).** `io.blobPut` принимает только string: вложения — текст,
  бинарь пришлось бы base64.
- **#12 (open).** cron у job нет; SLA-sweep — публичный `POST /v1/sweep`,
  внешний runner.
- **#60 (open).** нет исходящего HTTP/почты: уведомления только внутри БД.
- **#63 (open).** TTL-кэш рядом с sql-сервисом недоступен (A094), дедуп — в SQL.
- **#58 (open).** `assign` — последний выигравший: update без предусловия.

Проверки: `arcod check` — 0 ошибок / 21 W012 (нет примеров в контракте);
`smoke.sh` → PASS: аноним 401; tenant + 409 на дубль slug + 403 на чужой invite;
идемпотентный join; priority high по тексту; triage назначает owner; notify
создаёт уведомление; promote только owner; assign только staff; internal-заметка
скрыта от requester; публичный ответ уведомляет; чужое уведомление 403; вложение
в S3 читается; export только staff, queued → 409, готовый JSONL содержит заявку;
stats/audit; sweep 1 → 0 идемпотентно; resolve/повтор 409; ответ клиента
переоткрывает; изоляция второго tenant; пустой dead-letter.


## Перепроверка 27.11.2026 (перед 049)

Закрытых после прошлой проверки нет: последнее закрытие — **#57** (27.11,
10:07), он уже проверен перед 048 на `5e12c16`. #41 и #55 проверены 27.11 на
`8216371`. Чистое состояние не поднимал — нечего переоткрывать; arcod обновлён
до `b3530f1`.

## 049-content-moderation — пробелы (27.11.2026)

Новый пример: модерация контента с версиями политик, авто-скорингом, очередью
ревью, апелляциями и переоценкой после смены политики. Четыре внешние системы
(keycloak, postgres, redis, s3), пять провайдеров, три консьюмера (screen,
notify, rescreen).

- **#58 (open).** `io.update` без предусловия: два ревьюера, прочитавшие один
  `pending`, оба прошли бы проверку статуса. Гонку закрывает декларативное
  `unique Decision.itemId` — второй insert получает 409 и до update не доходит.
  CAS по-прежнему нужен для update без уникального ключа.
- **#12 (open).** cron у job нет: эскалация просроченной очереди и апелляций —
  публичный `POST /v1/sweep` с явным `now`, вызывается внешним runner'ом.
- **#64 (open).** `auth op` без `errors: Unauthorized` отдаёт 500; здесь
  `Unauthorized` объявлен во всех 18 auth-операциях, поэтому аноним получает
  401. Подтверждает тикет, обхода не потребовалось.
- **#60 (open).** исходящего HTTP/почты нет: уведомления ревьюерам только
  строками в БД, письма и webhook из job не отправить.
- **#48 (open).** `io.blobPut` принимает только строку: снимок проверки —
  JSON-текст, бинарные доказательства (скриншот) пришлось бы кодировать base64.
- **#63 (open).** TTL-кэш рядом с `sql`-сервисом недоступен (A094); дедуп и
  очередь — в Postgres.
- **#26 (open).** olap/clickhouse — только инфраструктура, аналитика по решениям
  считается `io.count`/`io.find`, а не в OLAP.

Новых issue нет: все ограничения уже покрыты открытыми тикетами. Проверки:
`arcod check` — 0 ошибок / 20 W012 (нет примеров в контракте); `smoke.sh` →
PASS (бутстрап админа, запрет самоповышения, авто-одобрение и S3-снимок, риск
70 и очередь, 403 автору, 409 на второе решение/апелляцию, 403 reviewer на
resolve, overturn, rescreen после политики v2, счётчики, идемпотентный sweep,
owner-only уведомления, аудит, пустой dead-letter).


## Перепроверка 27.11.2026 (перед 050)

Закрытых после прошлой проверки нет: последнее закрытие — **#57** (27.11,
10:07), проверен на чистом состоянии перед 048 (`5e12c16`). #41 и #55 —
27.11 на `8216371`. Чистый worktree не поднимался: переоткрывать нечего;
arcod обновлён до `290e329`, пример собран этим checkout'ом.

## 050-agent-orchestrator — пробелы (27.11.2026)

Новый пример: платформа LLM-агентов. Агент — промпт и закрытый allow-list
инструментов; прогон идёт через очередь, шаги durable, след и чек — в S3,
бюджет токенов останавливает петлю. Пять внешних систем (postgres, redis,
s3, OpenAI-совместимая модель, песочница инструментов на `endpoint`), два
консьюмера (execute, invoice).

- **#65 (open, новый).** `io.chat` возвращает только `{content, model}`;
  `usage` из ответа провайдера выбрасывается. Бюджет и счёт считаются оценкой
  `ceil(chars/4)` — расходится с реальным счётом.
- **#66 (open, новый).** В `llm.chat` нет `tools`/`tool_calls`: модель
  отвечает JSON-текстом по промпту, рантайм парсит строку.
- **#67 (open, новый).** `openai(baseUrl: "http://localhost:…")` попадает в
  контейнер как есть; `endpoint` после #42 такой адрес переписывает. Пришлось
  писать `host.docker.internal` в спеке.
- **#46 (open).** Отмена кооперативная: шаг с моделью/инструментом
  дорабатывает, `cancelled` ставится между шагами.
- **#12 (open).** cron у job нет: зависшие прогоны снимает
  `POST /v1/sweep` с явным `now`.
- **#56 (open).** Идемпотентный повтор `POST` с тем же `clientRef` возвращает
  тот же прогон, но с кодом 201.

Обход: `unique Run.clientRef` не допускает пустых значений, поэтому пустой
ref сервер заменяет uuid'ом и возвращает его клиенту.

Проверки: `arcod check` — 0 ошибок / 11 W012 (нет примеров в контракте);
`smoke.sh` → PASS: agent + 409 на дубль, прогон с инструментом и ответ по
наблюдению, след из S3, идемпотентный clientRef, возврат с суммой, запрет
инструмента вне allow-list, падение инструмента, budget_exceeded, отмена
running (200) и ранняя отмена, 409 на повторную отмену, счётчики и сумма,
фильтр по статусу, sweep зависшего прогона (идемпотентно), 404/400, пустой
dead-letter, счётчики мока модели и песочницы.
## Перепроверка 27.11.2026 (перед 051)

Закрытых после прошлой проверки нет: последнее закрытие — **#57** (27.11,
10:07), он проверен на чистом состоянии перед 048 (`5e12c16`). #41 и #55
проверены 27.11 на `8216371`. Чистый worktree не поднимался — переоткрывать
нечего; arcod обновлён до `290e329` (актуальный `origin/main`).

## 051-fraud-shield — пробелы (27.11.2026)

Новый пример: антифрод платёжного шлюза. Попытка принимается и уходит в
очередь, консьюмер считает правила (blocklist, лимит суммы, velocity,
внешний скор, дневной лимит мерчанта), пишет одно решение и открывает кейс
с доказательствами в S3. Пять внешних систем (postgres, redis, s3,
риск-вендор на `endpoint`, websocket), два консьюмера (score, notify).

- **#63 (open).** TTL-кэш рядом с `sql`-сервисом недоступен (A094):
  blocklist и velocity-окна читаются из Postgres. Для антифрода это горячая
  точка; `bind cache -> redis` при `uses store: sql` отклоняется на check.
- **#12 (open).** cron у job нет: переотправка зависших `pending` — публичный
  `POST /v1/sweep` с явным `now`, вызывается внешним runner'ом.
- **#58 (open).** `resolveCase` читает статус и делает `update` без
  предусловия: два ревьюера могут оба пройти проверку. Добавлен комментарий
  с шагами на примере 051.
- **#56 (open).** Повтор `POST /v1/merchants/:id/attempts` с тем же
  `clientRef` возвращает ту же попытку, но всегда 201.
- **#53 (open).** Доказательства из S3 отдаются записью `{key, content,
  bytes}`, а не байтами с content-type.
- **#48 (open).** `io.blobPut` принимает только строку: доказательства —
  JSON-текст, бинарные скриншоты пришлось бы кодировать base64.
- **#59 (open).** Консьюмер обязан вернуть объект: `undefined` уводит
  сообщение в dead-letter, хотя работа сделана.

Новых issue нет: все ограничения уже покрыты открытыми тикетами.

Проверки: `arcod check` — 0 ошибок / 14 W012 (нет примеров в контракте);
`smoke.sh` → PASS: правила четырёх видов, approved/review/declined,
идемпотентный `clientRef`, blocklist и доказательства в S3, лимит суммы,
скор 88 и причина вендора, fail-closed при 503, velocity на 4-й попытке,
дневной лимит через агрегат, resolve 200/409/404, отчёт за сутки в S3,
статистика, websocket-решение, идемпотентный sweep, пустой dead-letter.

## Перепроверка 27.11.2026 (перед 052)

Закрытых после прошлой проверки нет: последнее закрытие — **#57** (27.11,
10:07), он проверен на чистом состоянии перед 048 (`5e12c16`). #41 и #55
проверены 27.11 на `8216371`. Чистый worktree не поднимался — переоткрывать
нечего; arcod обновлён до `290e329` (актуальный `origin/main`).

## 052-warehouse-fulfillment — пробелы (27.11.2026)

Новый пример: склад 3PL. Партии с FEFO-резервом, backorder и разблокировка
приёмкой, документ сборки и этикетка в S3, отгрузка через перевозчика,
списание просрочки и предложение закупки планировщиком. Пять внешних систем
(postgres, redis, s3, перевозчик на `endpoint`, websocket), четыре
консьюмера (allocate, buildPick, shipOrder, restock).

- **#58 (open, комментарий).** Резерв — read-modify-write по `Batch.remaining`
  и `Product.reserved`; один консьюмер `allocate` сериализует выдачу, но
  `cancel` и `receive` идут из HTTP. Под нагрузкой возможен перепроданный
  остаток; нужен CAS по версии строки.
- **#61 (open, комментарий).** `io.queueDead()` без topic читает очередь
  топика `undefined` и возвращает `[]` — первая версия `GET /v1/dead`
  показывала пусто при трёх записях в `arcod:q:ship:dead`. Рабочий вызов —
  `io.queueDead("ship")`; операционный вид собирается по четырём топикам.
- **#12 (open).** cron у job нет: планировщик — публичный
  `POST /v1/planner/run` с явным `now`, вызывает внешний runner.
- **#53 (open).** Документ сборки и этикетка отдаются записью
  `{key, content, bytes}`, а не байтами с content-type.
- **#48 (open).** `io.blobPut` принимает только строку: этикетка — текст,
  PDF от перевозчика пришёлся бы кодировать base64.
- **#63 (open).** TTL-кэш рядом с `sql`-сервисом недоступен (A094): кэш
  карточек SKU и партий не сделать, только `find` в Postgres.
- **#60 (open).** Исходящего HTTP/почты из op нет; уведомления склада —
  только websocket, письма клиенту не отправить.

Новых issue нет: все ограничения уже покрыты открытыми тикетами.

Особенность рантайма (не баг, но грабли): тело job получает объект
именованных параметров. Для `job shipOrder(input: ShipInput)` приходит
`{ input: {...} }`, поэтому чтение `body.orderId` даёт `""` и сообщение
тихо подтверждается. В примере параметр заменён на скаляр `orderId`.

Проверки: `arcod check` — 0 ошибок / 16 W012 (нет примеров в контракте);
`smoke.sh` → PASS: каталог и партии, FEFO, документ сборки и этикетка в S3,
идемпотентный clientRef, отмена с возвратом остатков, backorder и restock,
503 перевозчика → retry 3 и dead letter, websocket allocated/picking,
списание просрочки и предложение закупки, идемпотентный планировщик,
статистика, 400/404/409.


## Перепроверка 30.11.2026 (перед 054) и новые пробелы

Чистое состояние: worktree `origin/main` = `d0af3fc`, без `.arcod` и старых
контейнеров, сборка через `node /tmp/arcod-verify/bin/arcod.mjs` (глобальный
npm link не трогали). После проверки перед 052 владелец закрыл 16 issue
(27.11–30.11). Все проверены на чистых спеках/примерах:

- **#10** — 10 параллельных `io.updateWhere(Counter, {name}, {seq:{inc:1}})`
  на kv-алиасе дали `seq: 10`, ни одного потерянного шага. `fixed`.
- **#12** — таймера в рантайме нет по решению владельца; `queuePublishLater`
  работает: сообщение с задержкой 1 с пришло после 2.2 с. `fixed`.
- **#46** — job с `io.remote(..., {signal: io.signal})` отменён из операции
  через `io.cancelJob`; фаза стала `cancelled`, сообщение подтверждено.
  `fixed`.
- **#48** — `io.blobPutBytes/GetBytes` и `file: "text/plain", "label.txt"`
  отдают байты с `content-disposition`; 054 скачивает этикетку. `fixed`.
- **#52** — `io.set`/`io.get` на kv-алиасе: 054 `relayScan` пишет live-ключ,
  `GET /v1/parcels/:id` читает его как объект. `fixed`.
- **#53** — ответ файлом: `content-type: text/plain`, `content-disposition:
  attachment; filename="label.txt"`, тело — 93 байта этикетки. `fixed`.
- **#56** — `status: created 201, existed 200`: первый POST 201, повтор с тем
  же `clientRef` — 200 и тот же id. `fixed`.
- **#58** — `io.update(..., { if: { version } })`: 10 параллельных
  read-modify-write с ретраем по `Conflict` дали `version: 10` и все 10
  символов. `fixed`.
- **#59** — bare-job с `return;` выполнил работу и подтвердился:
  `arcod:q:bare:dead` = 0. `fixed`.
- **#60** — `mail` + mailpit отправили письмо, `endpoint` + `io.remote`
  вызвали внешний сервис с `signal`. `fixed`.
- **#61** — `io.dead('scan')` и `GET /v1/dead` отвечают 200 `[]`.
  `fixed`.
- **#63** — `uses store: sql` + `uses live: kv` + `bind live -> redis`
  проходят `check`; `arcod_kv` в Postgres пуст, live-ключ лежит в Redis.
  `fixed`.
- **#64** — `auth op` без `errors: Unauthorized`: анонимный `GET /v1/me`
  отвечает 401 `{"error":"Unauthorized"}`, не 500. `fixed`.
- **#65** — `io.chat` вернул `usage {prompt:11, completion:7, total:18}`.
  `fixed`.
- **#66** — `io.chat(..., tools)` вернул `toolCalls: [{name:"lookup",
  arguments:{q:"parcel"}}]`. `fixed`.
- **#67** — `bind model -> openai(baseUrl: "http://localhost:9098/v1")`
  попал в compose как `http://host.docker.internal:9098/v1` плюс
  `extra_hosts: host-gateway`; запрос дошёл. `fixed`.

Новый пробел:

- **#69** — в мультиязычном модуле (node + python + go) `arcod check`
  печатает A106 «flat impl/create.mjs», хотя тело лежит в
  `impl/Hub/create.mjs`; `implBodiesFor` отдаёт плоский `Record<op, body>` и
  проверка теряет путь. `arcod build --impl` при этом собирает все три
  контекста. Спека и тела: `054-parcel-network/attempt-multilingual`.

Итог: 054-parcel-network — node-система, `smoke.sh` → PASS (postgres, redis
queue + kv, s3, mailpit; идемпотентные create/scan, байтовая этикетка,
live-позиция из kv, письмо, агрегат, dead-letter, 409/400/404). Полный
мультиязычный вариант сохранён как `partial` из-за #69.

## Перепроверка 30.11.2026 (перед 055) и новые пробелы

Закрытых после проверки перед 054 нет: в трекере остаётся один открытый
issue — #69. Он воспроизведён ещё раз на новой мультиязычной системе 055
(node + go + python): `check` печатает 6×A106 и W050 на go-тела, при этом
`build --impl` собирает три контекста, `run --impl` поднимает их, а
`smoke.sh` проходит полный сценарий. Комментарий с выводом добавлен в #69.

Новые пробелы:

- **#70** — A097 ловит поле записи `status: 'registered'` в теле операции
  с объявленными исходами `created/existed` и требует объявить «registered»
  как HTTP-исход. Обход: присваивать поле после литерала. 055,
  `impl/Api/createSample.mjs`.
- **#71** — Python-сервис не может владеть job-консьюмером: `check` чист,
  `build` отказывает «the Python kit does not carry job yet». В 055
  Python-шаг вызывается синхронно через `external service` + `io.remote`.

Итог: 055-sample-lab — три рантайма в одном модуле, 4 внешние системы
(postgres, redis queue+kv, minio, mailpit), `smoke.sh` → PASS
(идемпотентная регистрация, go-флаги по референсу, отчёт байтами из S3,
python-счёт с покрытием, письмо, повторный `quote` с тем же id, 400).
Статус `partial`: работает и проверено end-to-end, но `arcod check` не
пропускает смешанный модуль из-за #69.

## Перепроверка 30.11.2026 (перед 056) и новые пробелы

Закрытых после проверки перед 055 нет: в трекере остаются открытыми #69, #70,
#71; все закрытые закрыты 27.11 или раньше и уже перепроверены на чистом
состоянии (последняя — перед 054, `d0af3fc`). Повторный worktree не
поднимался: переоткрывать нечего. Компилятор обновлён до `4dba92f`.

#69 перепроверен на новом мультиязычном модуле 056: A106 больше не
печатается, `check` даёт 0 ошибок; остался ложный W050 на Go-телах
(`rate`, `ping`), хотя `build` и `run` их видят. Комментарий в #69.

Новые пробелы:

- **#72** — `datetime` в typed OLAP `where` уходит как ISO с `T`/`Z`, а
  ClickHouse 24.8 парсит параметр `DateTime64(3)` только как
  `YYYY-MM-DD HH:MM:SS.mmm`; запрос падает `Code: 457 BAD_QUERY_PARAMETER`.
  Обход — конвертировать перед `olapSelect`.
- **#73** — `build` пишет `.arcod/build/clickhouse/schema.sql`, но `run`
  его не применяет, а compose не публикует 8123 для `arcod migrate
  --olap-url`. Свежий volume: сервис healthy, таблицы нет, OLAP-запрос 503.
  056 (как и 053) применяет schema вручную в `smoke.sh`.
- **#74** — top-level имя тела может совпасть с внутренним именем рантайма:
  `const METRICS` в `recordUsage.mjs` прошёл `check` и `build`, но сервис
  упал на старте `Identifier 'METRICS' has already been declared`.
  `A093` ловит только коллизии между телами, не с рантаймом.

Знакомые ограничения, снова всплывшие: #70 (поле `status: '...'` в литерале —
исход; статусы присваиваются после литерала), #39 (общий модуль: helper
`chTime` пришлось развести на `chTimeSummary`/`chTimeSettle`), #56 (fixed,
использован: повтор POST → 200).

Итог: 056-usage-billing — Node edge + Go rater + Python documents, 3
консьюмера, 6 внешних систем (postgres, redis, clickhouse, minio, mailpit,
платёжный mock). `smoke.sh` → PASS: идемпотентный приём, OLAP-агрегат,
идемпотентное закрытие месяца, цена Go 100+150+200, налог Python 90, счёт
540, байты из S3, письмо, 503 → retry → paid, 409/400/404. Статус `done`:
`check` — 0 ошибок (W050 на Go — известный шум #69).

## 058-localization-hub — перепроверка и новые пробелы (30.11.2026)

Компилятор обновлён до `a73c1c2`. Закрытых после проверки перед 057 нет:
последнее закрытие в трекере — #67 (27.11), все закрытые уже перепроверены на
чистом состоянии (`d0af3fc`). Отдельный worktree не поднимался: переоткрывать
нечего.

Собран 058: node edge + Go segmenter + Python quality, 5 внешних систем
(keycloak, postgres, redis, minio, mailpit), 3 консьюмера. `check` — 0 ошибок /
17 предупреждений (W012 + два W050 на Go-тела), `smoke.sh` → PASS:
CSV в S3 → Go split (3 строки, 8 слов) → Node ingest; повторный импорт не
дублирует; Python даёт 100/70/60 за плейсхолдеры и глоссарий; need_review
нельзя approve (409), reject возвращает с причиной, исправленные строки
approve; publish v1/v2, JSON из S3 с `application/json` и `bundle.json`,
письмо владельцу, stats words=8, 403/404, пустой dead-letter.

Новые пробелы:

- **#76** — Go kit несёт только kv и queue: job-консьюмер не может прочитать
  S3-объект или SQL, поэтому импорт передаёт весь CSV через сообщение очереди.
  Для 3 строк нормально, для реального каталога — нет. Спека: 058,
  `impl/Segmenter/segment.go`, `impl/Api/importCsv.mjs`.
- **#69** (open) — W050 на `impl/Segmenter/ping.go` и `segment.go`:
  `check` пишет «no body in impl/», `build`/`run` их видят, smoke PASS.
  Комментарий с выводом добавлен.
- **#75** (open) — `migrations-service-segmenter/0001..0006` для Go-сервиса
  без sql; контейнер не запускается, но дерево сборки вводит в заблуждение.
  Комментарий добавлен.
- **#71** (open) — Python не может владеть job: quality-гейт сделан HTTP-
  сервисом, консьюмер — Node.
- **#39** (open) — общего impl-модуля нет: проверка членства продублирована
  в пяти телах под разными именами.

Итог: 058 — `done`, 5 внешних систем, 3 рантайма, 3 консьюмера.

## Перепроверка 01.12.2026 (перед 064) и 064-open-banking-recon

Компилятор обновлён до `30d128e` (python kv facade B183). Чистый worktree
`origin/main` = `30d128e`, без `.arcod` и контейнеров, сборка через
`node /tmp/arcod-verify/bin/arcod.mjs`, глобальный `npm link` не тронут.

Закрыты после прошлой проверки два issue, оба проверены на чистом состоянии:

* **#86** (io.remote бросает на 4xx) — **fixed**. Минимальная спека с внешним
  endpoint-моком, отвечающим `400 {"error":"Invalid","reason":"unknown country"}`:
  `POST /v1/pay` → 400 с объявленным `Invalid`, не 500. Throw остался только
  для не-JSON тела.
* **#87** (node/go kv — два пространства) — **fixed**. Минимальный модуль
  Node `Api` + Go `Meter` на одном `counters: kv`: `io.set('limit:x','100000')`
  → Go `io.KV.Get` → `{"value":"100000","found":true}`; Go `io.KV.Incr('usage:x',1)`
  → Node `io.counter('usage:x',1)` → 2. В Redis `msg:limit:x` (конверт) и
  сырой `usage:x` (счётчик) — как задумано в B174.

064-open-banking-recon — PASS: три рантайма (node + go + python), 6 внешних
систем (postgres, redis, s3, keycloak, mailpit, мок банка), два консьюмера
(Go-дедуп, Python-нормализация) и Node-джобы нормализации/сверки. `check` —
0 ошибок, 10 предупреждений (W012/W015). `smoke.sh`: 401/409, пять вебхуков
и идемпотентный повтор, Go поймал дубль (risk 60), Python свёл ссылки и
поставил комиссию 50, сверка 2/3/20000, CSV из S3 с телом банка, письмо,
403 для чужого.

Новые пробелы:

* **#88** — Python-кит не несёт blob: `uses files: blob` → A115, поэтому
  Python-нормализатор получает транзакции сообщением и не может прочитать
  выписку из S3.
* **#76** (open) — Go-кит без sql/blob: `expectedCurrency` едет в сообщении,
  сырой JSON архивирует Node. Комментарий с 064 добавлен.
* **#39** (open) — общего impl-модуля нет: `canonicalRef` продублирован в
  Go и Python; A093 ловит только совпадение имён. Комментарий добавлен.

Обходы: `phase` вместо `status` (#84), `io.set`/`io.counter` по одному
проводу (#87), 4xx банка читается из `{status, body}` (#86), CSV — `file:` +
`blobGetBytes` (#53/#81).

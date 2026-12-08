# Идеи проектов

Очередь идей для новых примеров. Автоматизация берёт первую со статусом `todo`
и реализует её. Список — стартовая точка, а не потолок: безумные идеи
приветствуются.

**Правило масштаба.** Проект — это система, а не «сервис + kv». Каждая строка
`todo` обязана иметь **минимум две внешние системы** (БД, очередь, S3, IAM,
почта, OLAP, внешний сервис). Цель — 3–5 провайдеров и хотя бы один фоновый
консьюмер или внешний вызов. Если идея укладывается в один kv/sql — она не
попадает в очередь. В README примера — таблица «компонент → provider».

Если для идеи не хватает возможности Arcod (типа, эффекта, провайдера,
генератора, семантики) — не повод отказаться: делаем сколько язык позволяет
сегодня, остальное в README и issue. `blocked` — если не работает вообще,
`partial` — если работает урезанно.

| # | Идея | Интеграции (мин. 2) | Статус |
|---|------|---------------------|--------|
| 001 | Expense splitter: совместные траты и балансы | — | done — [001-expense-splitter](001-expense-splitter/) |
| 002 | Webhook inbox: приём событий, идемпотентность, повторная доставка | — | done — [002-webhook-inbox](002-webhook-inbox/) |
| 003 | Совместная доска: комнаты, фигуры, слияние правок без потерь | — | done — [003-collab-board](003-collab-board/) |
| 004 | Мультиплеерный сервер пошаговой игры: комнаты, ходы, таймауты | — | done — [004-turn-clock](004-turn-clock/) |
| 005 | Распределённые блокировки: аренда, fencing token, продление | — | done — [005-fence-locks](005-fence-locks/) |
| 006 | Мини-поисковик: инвертированный индекс, BM25, сниппеты | — | done — [006-mini-search](006-mini-search/) |
| 007 | Векторное хранилище: эмбеддинги, IVF-индекс, фильтры | llm, kv | done — [007-vector-store](007-vector-store/) (`llm.embed` + `dim` в binding, ширина коллекции проверяется; smoke гоняет OpenAI-совместимый мок эмбеддера; ANN-провайдера в языке нет) |
| 008 | Движок workflow: состояния, таймеры, ретраи, компенсации | — | done — [008-flow-engine](008-flow-engine/) |
| 009 | Report pipeline: S3 → outbox → RabbitMQ → консьюмер → MySQL | blob, queue, sql | done — [009-report-pipeline](009-report-pipeline/) |
| 010 | Time-series API: приём через очередь, downsampling, retention | olap, queue, sql | done — [011-metric-lake](011-metric-lake/) (ClickHouse: сырые SampleEvent, range-scan и TTL 30d; rollup только monitor; smoke PASS) |
| 011 | Email-to-API мост: письмо → вебхук, вложение в S3, журнал | mail, blob, sql | done — [038-email-to-api](038-email-to-api/) (mail — внешний HTTP-провайдер: у capability нет эффектов, #33) |
| 012 | Feature store: online/offline консистентность, версии фич | sql, kv, olap | partial — [040-feature-store](040-feature-store/) (olap-адаптера нет, #26; kv-слой в arcod_kv, #37, #52) |
| 013 | Зоны доставки: полигоны и тарифы, кэш, геокодер | sql, kv, endpoint | done — [041-delivery-zones](041-delivery-zones/) (kv-кэш в SQL: A094/#37, Redis — очередь; обход зависания unique — #54) |
| 014 | Подписки и биллинг: пратейшн, dunning, счета, чеки | sql, queue, endpoint, mail | done — [013-billing-dunning](013-billing-dunning/) (proration нет, mail не подключён — #33, отложенный dunning — #12) |
| 015 | Anti-fraud: velocity-правила, лимиты, внешний скоринг | kv, olap, endpoint | partial — [051-fraud-shield](051-fraud-shield/) (5 систем: postgres, redis, s3, вендор, websocket; velocity — `io.count` по SQL, TTL-кэша рядом с sql нет #63; OLAP нет #26) |
| 016 | API-gateway: роутинг, ключи, квоты, журнал доступа | endpoint, kv, olap | blocked — нужен контекст запроса (headers/query/method) и wildcard upstream: #99 |
| 017 | Подписание документов: конверты, порядок, аудит, письма | sql, queue, blob, endpoint (mail) | done — [017-contract-signing](017-contract-signing/) |
| 018 | Лента рекомендаций: коллаборативная фильтрация, снапшоты моделей | olap, sql, blob | done — [042-recommendation-feed](042-recommendation-feed/) (olap заменён на sql+S3: адаптера нет, #26; 3 внешние системы: postgres, redis, s3) |
| 019 | GDPR-стирание: каскадный поиск PII и удаление по заданию | queue, sql, blob, endpoint | done — [015-gdpr-erasure](015-gdpr-erasure/) (kv заменён на строку аудита: #37) |
| 020 | Аукцион: ставки, антиснайпинг, закрытие лота, уведомления | sql, queue, mail | done — [016-auction](016-auction/) (mail — внешний endpoint: провайдера mail нет) |
| 021 | Коллаборативный редактор: OT/CRDT, курсоры, история версий | stream, sql, blob, queue | done — [044-collab-editor](044-collab-editor/) (серверный порядок операций, live-курсоры через websocket, снимки в S3 консьюмером; клиентский CRDT-rebase не реализован) |
| 022 | Планировщик встреч: слоты, часовые пояса, приглашения | sql, mail, queue | done — [045-meeting-scheduler](045-meeting-scheduler/) (mail → .ics в S3, partial) |
| 023 | Пайплайн CSV→отчёт: валидация, дедуп, агрегаты, ошибки | blob, queue, sql, olap | done — [053-csv-olap](053-csv-olap/) |
| 024 | Прокси-кэш внешнего API: TTL, stale-while-revalidate, метрики | endpoint, kv, olap | done — [069-proxy-cache](069-proxy-cache/) (Node; Redis kv+queue, ClickHouse olap, endpoint; stale-while-revalidate через `publishLater`; smoke PASS) |
| 025 | Модерация контента: очередь, роли, решения, апелляции | queue, identity, sql, mail | done — [049-content-moderation](049-content-moderation/) (4 системы: keycloak, postgres, redis, s3; 3 консьюмера; почта не подключена — уведомления внутри, #60) |
| 026 | Оркестратор LLM-агентов: инструменты, шаги, бюджет токенов | llm, sql, queue, blob, endpoint | done — [050-agent-orchestrator](050-agent-orchestrator/) (5 систем: postgres, redis, s3, модель, песочница инструментов; 2 консьюмера; бюджет — оценка, `io.chat` без `usage` #65, без `tools` #66) |
| 027 | Склад: резервы и партии, истечение брони, уведомления | sql, queue, blob, endpoint | done — [052-warehouse-fulfillment](052-warehouse-fulfillment/) (5 систем: postgres, redis, s3, перевозчик, websocket; FEFO, backorder+restock, планировщик; уведомления — websocket, почты нет #60; резерв атомарный через updateWhere guard/inc) |
| 028 | Тарифы SaaS: метеринг, счета, перерасход, чеки | olap, sql, queue, mail | done — [056-usage-billing](056-usage-billing/) (тарифы, метеринг в OLAP, счёт, налог и оплата; 3 рантайма) |
| 029 | Каталог: варианты и SKU, картинки, кэш витрины | sql, blob, kv | done — [073-catalog-hub](073-catalog-hub/) (3 рантайма node+go+python, 6 систем: postgres, redis, minio, keycloak, mailpit, ERP-мок; 4 задания; `transactional op` для товара+вариантов, `SkuTaken status 409`, `io.counter` при sql+kv, Go-валидация PNG и Python-аудит из S3; `check` 0 ошибок, smoke PASS; новые #106/#107) |
| 030 | Событийный лог: append-only, проекции, переигрывание, аналитика | sql, queue, blob, kv (olap нет: A076) | done — [043-event-log](043-event-log/) |
| 031 | Матчмейкер: рейтинг, очередь, подбор состава, отмена | sql, queue, blob, stream | done — [046-matchmaking-arena](046-matchmaking-arena/) (4 провайдера; ready-check через `sweep`, kv заменён lock-строкой: нет set-if-absent, #10) |
| 032 | Календарь слотов: пересечение часовых поясов, перенос, письма | sql, mail, queue | done — [045-meeting-scheduler](045-meeting-scheduler/) |
| 033 | Прямая загрузка в S3: подписанные ссылки, квоты, сироты | blob, identity, sql | blocked — нужен `blobSign` (presigned URL): #97 |
| 034 | Видеоплатформа: S3, очередь транскодинга, статусы, ссылки | blob, queue, sql, identity | done — [014-video-platform](014-video-platform/) |
| 035 | Магазин: каталог, заказы в очередь, оплата внешним сервисом, картинки | sql, queue, blob, endpoint, identity | partial — [010-shop-checkout](010-shop-checkout/) (sql, queue, blob, endpoint + consumer; IAM не подключён, find сломан) |
| 036 | Центр уведомлений: шаблоны, fan-out, почта, ретраи, аналитика | sql, queue, blob, endpoint, ids | done — [036-notification-center](036-notification-center/) (OLAP заменён строками в SQL: адаптера clickhouse нет, #26) |
| 037 | Приём данных: CSV в S3, задания, агрегаты в ClickHouse, отчёты | blob, queue, olap, sql | done — [053-csv-olap](053-csv-olap/) |
| 038 | Мультитенантный SaaS: IAM, изоляция, квоты, аудит, письма | identity, sql, kv, mail | done — [063-tenant-control](063-tenant-control/) (3 рантайма node+go+python, 6 систем: keycloak, postgres, redis, minio, mailpit, HTTP-сервисы Meter/Audit; Go-консьюмер `usage` и Python-консьюмер `audit`; `check` 0 ошибок, PASS; kv не межъязыковой — #87, лимит едет в сообщении) |
| 039 | Совместная работа: поток, БД, вложения в S3, присутствие | stream, sql, blob, kv | done — [072-teamroom](072-teamroom/) (3 рантайма node+go+python, 5 систем: postgres, redis, minio, keycloak, mailpit; Node — дверь, SQL и websocket; Go-архив в S3 по room_archived, Python — счётчики и дайджест; check 0 ошибок, smoke PASS; новый #105 — websocket-топик без авторизации) |
| 040 | Подписание документов: S3, IAM, аудит, приглашения, напоминания | blob, identity, sql, mail, queue | done — [017-contract-signing](017-contract-signing/) + [065-signing-desk](065-signing-desk/) |
| 041 | CI-оркестратор: очередь прогонов, артефакты в S3, статусы, отмена | queue, blob, sql, endpoint | done — [037-ci-orchestrator](037-ci-orchestrator/) |
| 042 | Биллинг: подписки, метеринг в OLAP, счета, чеки | sql, olap, queue, mail | done — [056-usage-billing](056-usage-billing/) (OLAP-метеринг, счёт, налог, оплата) |
| 043 | IoT-платформа: поток телеметрии, правила, алерты, история | sql, queue, blob, endpoint (olap/stream нет) | done — [039-iot-telemetry](039-iot-telemetry/) |
| 044 | Диспетчер выездов: заявки, автоподбор техника, фото в S3, уведомления | sql, queue, blob, endpoint | done — [012-field-dispatch](012-field-dispatch/) |
| 045 | Дежурства и инциденты: on-call, алерты с дедупом, SLA-эскалация, постмортем в S3, live-фид | sql, queue, blob, stream | done — [047-incident-response](047-incident-response/) |
| 046 | Help desk: мультитенантность, IAM, роли, SLA, вложения, выгрузки | identity, sql, blob, queue | done — [048-support-desk](048-support-desk/) |
| 047 | Сеть посылок: сканы, live-позиция, этикетка, письма | sql, kv, queue, blob, mail | partial — [054-parcel-network](054-parcel-network/) (node PASS; мультиязычный модуль node+python+go блокирует A106, #69) |
| 048 | Лаборатория анализов: приём образцов, авто-флаги, счёт страховой | sql, kv, queue, blob, mail | partial — [055-sample-lab](055-sample-lab/) (3 рантайма node+go+python, 4 системы: postgres, redis, minio, mailpit; PASS; `check` блокирует A106 #69, A097 на поле записи #70, Python без джобов #71) |
| 049 | Usage metering и биллинг: события в OLAP, тарифы, счёт, налог, оплата | sql, queue, olap, blob, mail, endpoint | done — [056-usage-billing](056-usage-billing/) (3 рантайма node+go+python, 6 систем: postgres, redis, clickhouse, minio, mailpit, платёжный mock; 3 консьюмера; `check` 0 ошибок, W050 на Go — #69; новые #72–#74) |
| 050 | Маркетплейс-эскроу: офферы, оплата в холд, сплит комиссии, возвраты | identity, sql, queue, blob, mail, endpoint | done — [057-marketplace-escrow](057-marketplace-escrow/) (3 рантайма node+go+python, 6 систем: keycloak, postgres, redis, minio, mailpit, платёжный mock; Go — консьюмер очереди `settle`; `check` 0 ошибок, W050 на Go-телах — #69, статус-литералы в `placeOrder` — #70, лишний `migrations-service-settlement` — #75) |
| 051 | Локализация: импорт строк, переводы, контроль качества, публикация бандла | sql, queue, blob, mail, identity | done — [058-localization-hub](058-localization-hub/) (3 рантайма node+go+python, 5 систем: keycloak, postgres, redis, minio, mailpit; Go-консьюмер импорта, Python QC, 2 Node-консьюмера; `check` 0 ошибок, W050 на Go — #69; новый #76: Go без blob/sql) |
| 052 | Платформа онлайн-курсов: видео в S3, транскодер, прогресс в Go, квизы в Python, сертификаты | sql, queue, blob, identity, mail, endpoint | done — [059-course-platform](059-course-platform/) (3 рантайма node+go+python, 6 систем: keycloak, postgres, redis, minio, mailpit, транскодер-mock; 3 консьюмера; `check` 0 ошибок, W050 на Go — #69; новые #77 (A003 на комментарий), #78 (одно имя операции в двух service)) |
| 053 | Трэвел-оркестратор: пакеты перелёт+отель, сага с компенсациями, ваучер | sql, queue, blob, identity, mail, endpoint | done — [060-trip-orchestrator](060-trip-orchestrator/) (3 рантайма node+go+python, 6 систем: keycloak, postgres, redis, minio, mailpit, мок трёх вендоров; сага 4 шага и 4 компенсации; `check` 0 ошибок; новые #79 (`io.incr` на postgres), #80 (нет хука исхода саги), #81 (media type с charset)) |
| 054 | Клиринг счетов-фактур: пакет в S3, Go-валидация из объекта, налоговый шлюз, квитанция, аудит | sql, queue, blob, identity, mail, endpoint | partial — [061-tax-invoice-clearing](061-tax-invoice-clearing/) (3 рантайма node+go+python, 6 систем: postgres, redis, s3, keycloak, mailpit, мок налогового шлюза; Go-валидатор читает S3, Go-архив и Python-аудит — консьюмеры; Node-консьюмеры/саги не стартуют #82 → регистрация синхронная; Go S3-префикс #76 переоткрыт; #83, #84, #85) |
| 055 | Payroll run: табели, налоги по странам, банковский файл, письма, сверка | sql, queue, blob, identity, mail, endpoint | done — [062-payroll-run](062-payroll-run/) (3 рантайма node+go+python, 6 систем: postgres, redis, s3, keycloak, mailpit, мок банка; Python считает налоги и ведёт аудит, Go проверяет IBAN и собирает CSV, оба — консьюмеры; `check` 0 ошибок, smoke PASS; обходы #82, #83, #84, #85, #76) |
| 056 | Банковская сверка: вебхуки банка, дедуп и velocity в Go, нормализация в Python, матчинг в Postgres, отчёт в S3, письмо | sql, kv, queue, blob, identity, mail, endpoint | done — [064-open-banking-recon](064-open-banking-recon/) (3 рантайма node+go+python, 6 систем: postgres, redis, s3, keycloak, mailpit, мок банка; Go-консьюмер дедупа и Python-консьюмер нормализации; `check` 0 ошибок, smoke PASS; новые #88 (Python без blob), #39 (дублирование canonicalRef), #76 (Go без sql/blob); проверены закрытые #86, #87) |
| 057 | Клиринг подписей: конверты, порядок подписантов, напоминания, сертификат, аудит | sql, kv, queue, blob, identity, mail | done — [065-signing-desk](065-signing-desk/) (3 рантайма node+go+python, 5 систем: postgres, redis, s3, keycloak, mailpit; Go-гард и Python-аудит — консьюмеры, отложенное напоминание; `check` 0 ошибок, smoke PASS; журнал аудита в Redis из-за #89/#92, ручной SHA-256 из-за #91, счётчики Go через INCRBY 0 из-за #90) |
| 058 | Feature flags и A/B: снимок в Redis, Go-оценка, Python-статистика, отчёт в S3 | sql, kv, queue, blob, olap, identity, mail | done — [066-flag-forge](066-flag-forge/) (3 рантайма node+go+python, 6 систем: postgres, redis, clickhouse, minio, keycloak, mailpit; Python-консьюмер телеметрии и z-тест, Node-архив в ClickHouse и завершение с CSV; `check` 0 ошибок, smoke PASS; #89 воспроизведён в одном сервисе — entity + outbox, комментарии #90/#91) |
| 059 | Углеродный реестр: выпуск партий и блоков серийных номеров, передачи, погашение, сертификат, аудит | sql, queue, blob, olap, identity, mail | done — [067-carbon-registry](067-carbon-registry/) (3 рантайма node+go+python, 6 систем: postgres, redis, s3, clickhouse, keycloak, mailpit; Python — единственный SQL-писатель, Go-guard читает аттестацию из S3, 3 консьюмера; `check` 0 ошибок, smoke PASS; #93 (blob-префикс `objects/` у Node и не у Go) в силе; #94 закрыт: `actor()` отдаёт email, `createProject` больше не верит телу) |
| 060 | Код-фордж: репозитории, коммиты-деревья в S3, pull request, Go-diff, Python-политика ревью, merge, CI-вебхук | sql, queue, blob, identity, mail, endpoint | done — [068-code-forge](068-code-forge/) (3 рантайма node+go+python, 6 систем: postgres, redis, s3, keycloak, mailpit, CI-хук; 4 консьюмера, 11 W012 на пробы; одобряет Python, diff считает Go; `check` 0 ошибок, smoke PASS; новый #95 — Python `io.publish` против `queuePublish` у Node/Go; комментарии в #88, #93; #94 закрыт — `createRepo` берёт владельца и адрес из токена) |
| 061 | Auth service: регистрация, вход, сброс пароля, сессии, письма | sql, hash, mail, kv, identity | done — [071-identity-vault](071-identity-vault/) (3 рантайма node+go+python, 5 систем: postgres, redis, mailpit, Go-issuer, мок утечек; password scrypt + digest reset-токенов, HMAC-сессии, Python-риск и 2 консьюмера; `check` 0 ошибок, smoke PASS; новый #103 — `io.counter` при sql+kv, #104 — своя ошибка всегда 500) |
| 062 | Analytics lake: события → OLAP → отчёты, без SQL-проекций | olap, queue, blob, sql, mail | done — [074-analytics-lake](074-analytics-lake/) (3 рантайма node+go+python, 5 систем: postgres, redis, clickhouse, minio, mailpit; Go-нормализатор читает сырой NDJSON из S3 и пишет чистую пачку, Python-дайджест считает сырой архив, Node грузит в ClickHouse и собирает CSV-отчёт; 4 задания; `check` 0 ошибок, smoke PASS; новые #108 (нет атомарного claim), #109 (нет appendMany), #96 — OLAP только у Node) |
| 063 | Vector search: эмбеддинги, ANN, фильтры | llm, queue, blob, sql, mail | partial — [075-knowledge-hub](075-knowledge-hub/) (3 рантайма node+go+python, 5 систем: postgres, redis, s3, llm, mailpit; Python чанкинг, Go content guard, Node эмбеддинги/поиск/ответ; точный косинус по JSONB, ANN нет; `check` 0 ошибок, smoke PASS; новый #112) |
| 064 | Scheduler: периодические job, delayed fan-out, retry | queue, sql | done — [079-schedule-forge](079-schedule-forge/) (3 рантайма node+go+python, 6 систем: postgres, redis, s3, keycloak, mailpit, шлюз-мок; 7 заданий: Node-часы/доставка/итог/отчёт, Go-планировщик и коллектор, Python-аналитик; cron-цикл собран из `publishLater`, ретрай 503 отложенным сообщением; `check` 0 ошибок, smoke PASS; обходы #12/#40, #90, #110) |
| 065 | Geo zones: полигоны, point-in-polygon, тарифы | sql, endpoint, kv | todo — geometry/PostGIS нет |
| 066 | Пульт инцидентов: шторм алертов, дедуп, эскалация, таймлайн, улики с хеш-цепочкой, постмортем, аналитика | identity, sql, kv, blob, stream, queue, olap, llm, endpoint, mail, hash, ids | done — [070-incident-command](070-incident-command/) (все 12 capabilities, 3 рантайма, 7 систем; Go-клапан дедупа, Python — единственный SQL-писатель, Node — дверь и потребители; smoke PASS: один инцидент на шторм, первый ack, эскалация, хеш-цепочка, постмортем, соседи по эмбеддингам, ClickHouse-аналитика) |
| 067 | RTB-биржа рекламы: аукцион второй цены, три DSP, частотный кап, пейсинг бюджета, счёт в S3 | sql, kv, queue, blob, olap, identity, mail, endpoint | done — [067-bid-exchange](067-bid-exchange/) (3 рантайма node+go+python, 6 систем: postgres, redis, clickhouse, minio, keycloak, mailpit + три DSP-мока; Go-пейсер на сырых счётчиках Redis, Python-счёт из S3-снимка; `check` 0 ошибок, smoke PASS; #110 — два SQL-сервиса в одной базе не стартуют, поэтому счёт пишет Node; #111 — W048 на пойманный `io.remote`) |

| 068 | Платёжный леджер: счета, идемпотентные пополнения, переводы одной транзакцией, Go-гард квитанций, батч-аналитика, CSV-выписка, live-лента | sql, kv, queue, stream, blob, olap, identity, mail, endpoint | done — [076-payment-ledger](076-payment-ledger/) (3 рантайма node+go+python, 7 систем: postgres, redis, s3, clickhouse, keycloak, mailpit, FX-мок; `io.claim`, `auth transactional op`, `request()`, `actor().email`, Go regexp + blob, Python blob+kv; `check` 0 ошибок, smoke PASS; #109/#110 переоткрыты, новые #113/#114) |
| 069 | Backup vault: инкрементальные снимки, content-addressed блоки, проверка чтением, restore и дедуп | sql, kv, queue, blob, mail, identity, hash | done — [078-backup-vault](078-backup-vault/) (3 рантайма node+go+python, 5 систем: postgres, redis, s3, keycloak, mailpit; Go-чанкер 8 КиБ блоков, Python-верификатор перечитывает каждый блок, Node собирает restore и сверяет sha256; `check` 0 ошибок, smoke PASS: 7 блоков, второй снимок 8192/42798, download совпал; новые #115 (лимит тела 64 КиБ) и #116 (бинарный digest)) |
| 070 | Factory OEE: заказы на работу, пачки счётчиков из S3, простои, SPC-качество и rollup OEE в ClickHouse | sql, kv, queue, blob, olap, identity, mail, endpoint | done — [077-factory-oee](077-factory-oee/) (3 рантайма node+go+python, 7 систем: postgres, redis, s3, clickhouse, keycloak, mailpit, ERP-мок; Go-консьюмер читает NDJSON из S3, Python — выборку и Cp/Cpk, Node — дверь, SQL, OEE-rollup; `check` 0 ошибок, smoke PASS: 39 good, 130 s простоя, `capable`, rebuild идемпотентен; #109 подтверждён, новый #118) |
| 071 | Data room для M&A: потоковые загрузки в S3, Go-инспектор sha256/маркер, сага публикации на internal op, CSV-выгрузка на Python | sql, kv, queue, blob, olap, stream, mail, identity, hash | done — [080-data-room](080-data-room/) (3 рантайма node+go+python, 6 систем: postgres, redis, s3, clickhouse, keycloak, mailpit; 4 консьюмера; `bytes(max: 16mb)`, multipart 8.5 MiB, internal op saga, TTL-дедуп, csv; check 0 ошибок, smoke PASS; #115 переоткрыт (bytes только первым), #118 переоткрыт (MergeTree не дедуплицирует), новые #127/#128) |
| 072 | Таможенный брокер: декларации, HS-классификация в Go, denied-party скрининг в Python, подача в таможенный шлюз | sql, queue, blob, olap, identity, mail, endpoint | done — [081-customs-clearance](081-customs-clearance/) (3 рантайма node+go+python, 7 систем: postgres, redis, s3, clickhouse, keycloak, mailpit, мок таможни; 4 консьюмера; `check` 0 ошибок, smoke PASS: Go-пошлина, Python-скрининг, 503→ретрай, inspection без шлюза; новые #129, подтверждены #127/#128) |
| 073 | Авиакомпания: расписание экипажей, допуски, ротация, обмен с CrewAPI | sql, kv, queue, blob, mail, endpoint | done — [082-crew-rotation](082-crew-rotation/) (3 рантайма node+go+python, 6 систем: postgres, redis, s3, keycloak, mailpit, crew desk mock; Go-аудитор допусков и duty/rest, Python-fatigue и CSV, Node-дверь и финализация; `check` 0 ошибок, smoke PASS; #110 подтверждён — Python без SQL, новый #130) |
| 074 | Телемедицина: записи, видеосессии, рецепты, страховые claims, напоминания | identity, sql, queue, blob, stream, mail, endpoint | todo |
| 075 | Муниципальные разрешения: заявки, инспекции, платежи, публичный реестр | identity, sql, blob, queue, mail, endpoint | todo |

## Покрытие capability (по `use capability` в 54 проектах)

| capability | примеров | где |
|---|---:|---|
| ids | 54 | везде |
| queue | 53 | везде, кроме 001 |
| sql | 51 | везде, кроме 001/002/069 |
| blob | 44 | 009+ |
| kv | 24 | 001–008, 013, 040–043, 054, 055, 064–069, 074, 081 |
| mail | 18 | 054+ |
| identity | 16 | 048+ |
| stream | 8 | 003, 004, 044, 046, 047, 051, 052 |
| olap | 7 | 053, 056, 066, 067, 069, 074, 081 |
| llm | 1 | 050 |
| hash | 2 | 070, 071 |
| endpoint | 4 | 069–071, 081 (остальные внешние вызовы идут через `external service`) |

Пробелы: `llm` показан один раз (050), `olap` — в шести проектах и только у Node (#96); `identity` в 071 не объявлен (аккаунты свои), `stream` — только в старых примерах.

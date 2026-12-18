# arcod-samples

[![samples](https://github.com/chubakur/arcod-samples/actions/workflows/samples.yml/badge.svg)](https://github.com/chubakur/arcod-samples/actions/workflows/samples.yml)

Песочница для языка [Arcod](https://github.com/chubakur/arcod): каждый каталог —
отдельный небольшой backend-проект, описанный одним `.arc`-файлом и реализацией
операций в `impl/*` (Node, Go, Python).

Цель — проверять язык на разнообразных и смелых задачах, а не собирать
коллекцию одинаковых CRUD. Список идей не ограничен текущими возможностями
Arcod: если чего-то не хватает — это фиксируется в issue, а не отменяет идею. Найденные ограничения и баги уходят в issue
[`chubakur/arcod`](https://github.com/chubakur/arcod/issues).

Проект — это система: минимум две внешние системы (БД, очередь, S3, IAM, почта,
OLAP), а не «сервис + kv». Мелкие идеи откладываются в пользу крупных.

## Проекты

| # | Проект | Идея | Возможности Arc |
|---|--------|------|-----------------|
| 001 | [expense-splitter](001-expense-splitter/) | Совместные траты и балансы | `kv`, `ids`, типы-записи, ошибки, валидация |
| 002 | [webhook-inbox](002-webhook-inbox/) | Вебхуки: идемпотентность, очередь, повторы, DLQ | `kv`, `queue`, `jobs`, `ids`, retry, дедупликация |
| 003 | [collab-board](003-collab-board/) | Совместная доска: слияние правок без потерь | `kv`, `stream` (websocket), `ids`, идемпотентность |
| 004 | [turn-clock](004-turn-clock/) | Пошаговые партии: банк времени, таймауты, переподключение | `kv`, `stream`, `ids`, `datetime`, проекция журнала |
| 005 | [fence-locks](005-fence-locks/) | Распределённые аренды: fencing token, продление, guard от зависшего держателя | `kv`, `ids`, `unique` как атомарный claim, составные списки в examples |
| 006 | [mini-search](006-mini-search/) | Мини-поисковик: инвертированный индекс, BM25, сниппеты | `kv`, курсорная пагинация, составной `unique`, examples как тесты |
| 007 | [vector-store](007-vector-store/) | Векторное хранилище: IVF-индекс, фильтры по метаданным, гибридный текст | `kv`, `ids`, составной `unique`, k-means и ANN в песочнице `impl` |
| 009 | [report-pipeline](009-report-pipeline/) | Отчёт: S3 → очередь → консьюмер → MySQL, retry | `blob`, `queue`, `sql`, `ids`, outbox, consumer |
| 056 | [usage-billing](056-usage-billing/) | Usage metering: события в ClickHouse, тарифы Go, налог и счёт Python, оплата | `sql`, `queue`, `olap`, `blob`, `mail`, `ids`, 3 языка, 3 консьюмера |
| 057 | [marketplace-escrow](057-marketplace-escrow/) | Эскроу-маркетплейс: холд оплаты, сплит комиссии в Go, возвраты, выписка Python | `sql`, `queue`, `kv`, `blob`, `mail`, `identity`, 3 языка, Go-консьюмер, `roles: admin` |
| 058 | [localization-hub](058-localization-hub/) | Локализация: CSV-импорт в Go, QC-скоринг Python, ревью и JSON-бандлы в S3 | `sql`, `queue`, `kv`, `blob`, `mail`, `identity`, 3 языка, Go-консьюмер, Python-сервис, 5 систем |
| 059 | [course-platform](059-course-platform/) | Онлайн-курсы: видео в S3 через транскодер, счётчики прогресса в Go, квизы Python, сертификаты | `sql`, `queue`, `kv`, `blob`, `mail`, `identity`, 3 языка, 3 консьюмера, 6 систем |
| 060 | [trip-orchestrator](060-trip-orchestrator/) | Трэвел-сага: перелёт, отель, оплата и ваучер; компенсации и возврат мест | `sql`, `queue`, `kv`, `blob`, `mail`, `identity`, `saga`, 3 языка, 3 консьюмера, 6 систем |
| 061 | [tax-invoice-clearing](061-tax-invoice-clearing/) | Клиринг счетов: пакет в S3, Go-валидация из объекта, налоговый шлюз, квитанция, аудит | `sql`, `queue`, `blob`, `mail`, `identity`, `endpoint`, 3 языка, 2 консьюмера, 6 систем |

Очередь идей — [IDEAS.md](IDEAS.md). Журнал фидбека и перепроверка закрытых issue — [ISSUES.md](ISSUES.md).

**Про «Чего не хватило» в README примеров.** Раздел заводится только под
реально отсутствующую в Arcod возможность: пункт + номер issue, чтобы потом
перепроверить. Пока issue открыт — пункт живёт в README; как только фикс
проверен, раздел (или закрытый пункт) из README удаляется, история остаётся
в ISSUES.md. Если пробелов нет — раздела нет.

## Структура каталога

```
NNN-slug/
  README.md   — описание, API, запуск, впечатления от Arc
  main.arc    — модель сервиса
  impl/*.mjs  — тела операций (песочница io)
  smoke.sh    — сборка, запуск, проверки по HTTP
```

## Требования

- Node.js >= 24 (так объявлено в `engines` самого Arcod)
- `arcod` из `chubakur/arcod`: клон и `npm ci`, в npm пакета пока нет
- Docker — только для `run` и `smoke.sh`; `check` работает без него

```bash
git clone https://github.com/chubakur/arcod.git
cd arcod && npm ci --no-audit --no-fund && npm link   # даёт команду arcod
```

## Общие команды

```bash
cd NNN-slug
arcod check                 # модель и предупреждения, без Docker
arcod build --impl          # генерация .arcod/build
arcod run --impl --port ... # docker compose
./smoke.sh                  # e2e-проверка проекта
```

## Что проверяет CI

`.github/workflows/samples.yml` собирает язык из `chubakur/arcod@main`
(`npm ci`, без npm-реестра) и делает две вещи:

- **check** — `arcod check` по каждому каталогу с `main.arc`. Ошибка в модели
  валит джоб и называет каталог; предупреждения не валят.
- **smoke** — `./smoke.sh` на четырёх представителях, по одному на форму стека:
  `001` (kv), `009` (mysql + s3 + очередь), `036` (почта через Mailpit),
  `053` (OLAP на ClickHouse). Красная строка матрицы называет возможность,
  которая не выжила в реальном контейнере.

Ветка и коммиты: `main`, тема коммита — `NNN: ...`.

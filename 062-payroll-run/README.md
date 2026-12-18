# 062 — Payroll run

Расчёт зарплаты: HR ведёт сотрудников, сотрудник подаёт табель за месяц, а
запуск payroll превращает табели в расчётные листки. Налоги и социальные
взносы считает Python-сервис по таблицам стран; одобрение запуска отдаёт
net-строки Go-банкиру, тот проверяет каждый IBAN по mod-97 и собирает
банковский CSV. CSV кладётся в S3, сотрудникам уходят письма через Mailpit,
а два фоновых консьюмера (Go — сверка, Python — аудит) читают событие оплаты.

## Компоненты

~~~
                    ┌────────────────┐
  browser / curl ──▶│   Api (Node)   │── Postgres: Employee, Timesheet,
                    │   Keycloak     │              PayRun, Payslip
                    │   Mailpit      │── Redis: queue + kv
                    └───┬────────┬───┘── S3: payroll/<run>/bank.csv
                        │        │
        HTTP payslip    │        │ HTTP bank-file
                        ▼        ▼
              ┌──────────────┐  ┌──────────────┐
              │ Payroll (Py) │  │ Banker (Go)  │
              │ tax/social   │  │ IBAN + CSV   │
              └──────┬───────┘  └──────┬───────┘
                     ▲                 ▲
        queue: audit │                 │ queue: exports
                     └─────── Api ─────┘
                        │
                        │ HTTP POST /bank/payments
                        ▼
                 bank mock (host:8093)
~~~

## Компонент → provider

| Компонент | Язык | Provider / система | Что делает |
|---|---|---|---|
| Api | Node | postgres | Employee, Timesheet, PayRun, Payslip; уникальные username, (employeeId, month), month |
| Api | Node | redis (queue) | топики audit и exports, dead-letter |
| Api | Node | redis (kv) | читает вердикт Go-сверки |
| Api | Node | s3 | банковский CSV payroll/<runId>/bank.csv |
| Api | Node | keycloak | вход, роль admin для HR-операций |
| Api | Node | mailpit | письма о выплате каждому сотруднику |
| Api | Node | endpoint | банковский шлюз (мок на хосте) |
| Payroll | Python | redis (kv) | таблицы налогов/взносов, счётчики аудита |
| Payroll | Python | redis (queue) | консьюмер auditPaid |
| Banker | Go | redis (kv) | вердикт сверки recon:<runId> |
| Banker | Go | redis (queue) | консьюмер reconcile |

Шесть внешних систем: postgres, redis, s3 (moto), keycloak, mailpit и мок
банка. Три рантайма: Node, Go, Python. Два фоновых консьюмера.

## API

| Метод | Путь | Роль | Назначение |
|---|---|---|---|
| POST | /v1/employees | admin | создать сотрудника (username = Keycloak preferred_username) |
| GET | /v1/employees | admin | список активных сотрудников |
| POST | /v1/timesheets | сотрудник | табель {month, daysWorked, overtimeHours}, один на месяц |
| GET | /v1/my/payslips | сотрудник | свои расчётные листки |
| POST | /v1/runs | admin | запуск за месяц; Python считает каждый листок |
| POST | /v1/runs/:id/approve | admin | банковский файл, платёж, письма, события; 200 |
| GET | /v1/runs/:id | admin | состояние запуска |
| GET | /v1/runs/:id/bank-file | admin | text/csv из S3 |
| GET | /v1/runs/:id/reconciliation | admin | вердикт Go-консьюмера |
| GET | /v1/stats | admin | SQL-счётчики и суммы + аудит Python |
| GET | /v1/dead | публично | dead-letter обоих топиков |

Gross = base * daysWorked / 22 + overtimeHours * base * 3 / 320 (1.5 ставки).
Налог и взносы: DE 20/20, FR 22/21, GB 20/12, PL 12/18, NL 21/19 — всё в
базисных пунктах, округление половины вверх.

## Запуск

~~~bash
cd 062-payroll-run
arcod check
arcod build --impl --port 8090
./smoke.sh          # сборка, запуск, HTTP-проверки, PASS
arcod run --down --impl   # остановка
~~~

Smoke поднимает мок банка на 8093, основные порты — 8090 (Node), 8091 (Go),
8092 (Python).

## Опыт использования Arc

Что сработало хорошо:

* три рантайма в одном модуле: Node-край, Go-банкир и Python-расчётчик;
  чек прошёл без ошибок, сборка и запуск — с первого полного прогона;
* Go-сервис с HTTP-операцией и job-консьюмером в одном service, Python — с
  HTTP-операцией и консьюмером; оба консьюмера реально отработали в smoke;
* unique по составному ключу (Timesheet.employeeId, month) и по строке
  (PayRun.month, Employee.username) — без синтетических полей;
* файл отдаётся байтами с text/csv (тот же путь, что в 054/061);
* io.remote к трём разным сервисам и мок-банку, включая host.docker.internal.

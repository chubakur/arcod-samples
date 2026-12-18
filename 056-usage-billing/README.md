# 056 — Usage Billing: metering, OLAP, three runtimes

A SaaS metering and invoicing system. Customers post usage events; a Node
consumer appends them to ClickHouse; a monthly close reads the aggregates,
prices them in **Go**, renders tax and the printable invoice in **Python**,
stores the bytes in S3, mails the customer and charges an external payment
processor. The edge is **Node**. The three runtimes share one contract.

## Components

```
client ──POST /v1/usage──▶ Api (node) ──sql──▶ Postgres (account, inbox)
                              │
                              │ queue "usage"
                              ▼
                         ingestUsage ──append──▶ ClickHouse (UsageEvent)
                              │
                              │ row status: stored
                              ▼
client ──POST /periods──▶ Api ──queue "close"──▶ settlePeriod
                                                    │
                                    olapSelect ◀────┤ sums by metric
                                                    │
                              HTTP rate ──▶ Rater (go) ──▶ Quote (cents)
                                                    │
                              HTTP render ─▶ Documents (python) ──▶ body + tax
                                                    │
                              S3 bytes ─────────────┤ invoice.txt
                              mail ─────────────────┤ Mailpit
                              queue "invoice" ──────▼
                                              charge ──HTTP──▶ payments (mock)
```

| Component | Provider / runtime |
|---|---|
| `Api` edge, 3 consumers | `language: node` (default emitter) |
| `Rater` | `language: go` (port-kit) |
| `Documents` | `language: python` (stdlib slice) |
| accounts, usage inbox, periods, invoices | `sql` → Postgres 16 |
| queue `usage`, `close`, `invoice` | `queue` → Redis 7 |
| usage rows and aggregates | `olap` → ClickHouse 24.8 |
| invoice bytes | `blob` → MinIO/moto |
| invoice letters | `mail` → Mailpit |
| card charge | external service `Payments` → host mock on 8099 |

Six external systems: Postgres, Redis, ClickHouse, S3, Mailpit and the payment
processor. Three runtimes and three consumers in one module.

## API

| Method | Route | Who | What |
|---|---|---|---|
| POST | `/v1/accounts` | Api | create a tenant; duplicate slug 409 |
| GET | `/v1/accounts/:id` | Api | the account row |
| POST | `/v1/usage` | Api | accept an event; 201 first, 200 for the same `eventId` |
| GET | `/v1/accounts/:accountId/usage?from=&to=` | Api | typed OLAP sum by metric |
| POST | `/v1/accounts/:accountId/periods` | Api | queue a month close; 201 first, 200 for the same period |
| GET | `/v1/periods/:id` | Api | close progress |
| GET | `/v1/invoices/:id` | Api | invoice with cents and payment state |
| GET | `/v1/invoices/:id/file` | Api | `text/plain` invoice bytes from S3 |
| POST | `/v1/rate` | Rater (go) | price three metered products, 200 |
| POST | `/v1/render` | Documents (python) | tax and printable body, 200 |
| GET | `/v1/rater/ping` | Rater (go) | liveness of the Go runtime |

Topics: `usage` (Api → ingestUsage), `close` (Api → settlePeriod),
`invoice` (settlePeriod → charge).

## What the scenario proves

1. **Inbox idempotency.** `unique UsageRecord.eventId` plus a find-first body:
   the replay answers 200 with the same row; a bad metric is 400.
2. **OLAP at the consumer.** `ingestUsage` appends one row per inbox row and
   marks it stored; the typed `olapSelect` returns 15000/20/50.
3. **Month close is a durable request.** The period row is queued; a repeated
   close is 200 with the same id, and a second invoice cannot exist because
   `unique Invoice.periodId` and `unique Period.(accountId, period)`.
4. **Go pricing.** Starter includes 10k calls, 5 GB and 10 GB; 5000 extra
   calls cost 100 cents, 15 GB cost 150, 40 GB cost 200, subtotal 450.
5. **Python tax and layout.** 20% tax is 90 cents, total 540; the returned body
   is stored as bytes and read back with `content-type: text/plain`.
6. **Retry to paid.** The payment mock answers 503 on the first call; the
   `charge` consumer retries and the invoice becomes `paid` with the ref of
   the second attempt.
7. **Mail.** The invoice letter reaches Mailpit with the month and the tenant.

## Run

```bash
cd 056-usage-billing
arcod check                 # 0 errors; W050 on Go bodies is the known warning
arcod build --impl --port 8096
arcod run --impl --port 8096
./smoke.sh                  # builds, starts, drives the chain, prints PASS
arcod run --down --impl     # or: docker compose -f .arcod/build/docker-compose.yml down -v
```

`smoke.sh` starts a small payment mock on the host port 8099 and tears the
stack down afterwards. The ClickHouse DDL is applied by the script from
`.arcod/build/clickhouse/schema.sql`; `run` alone does not apply it.

## Experience with Arc

What worked well:

- **One contract, three emitters.** `build --impl` produced `service/`,
  `service-rater/` and `service-documents/` from one `main.arc`, with ports,
  env, migrations and the compose file. No hand-written glue.
- **OLAP is usable from a body.** `io.olapAppend` and `io.olapSelect` with
  `sum`, `groupBy` and `gte/lt` produced the month aggregate without SQL.
- **Cross-language calls are ordinary effects.** `RaterApi.rate` and
  `DocumentApi.render` are declared in the same contract and reached with
  `io.remote`; the Go and Python services answer the same routes.
- **Three consumers and two 200 outcomes.** `ingestUsage`, `settlePeriod`
  and `charge` run in one Node service; the first and second POSTs use
  `status: created 201, existed 200` and a replay really answers 200.
- **Bytes and mail.** `blobPutBytes/blobGetBytes` delivered a real
  `text/plain` download; `mail.send` reached Mailpit.
- **Endpoint localhost rewrite.** `bind Payments -> endpoint(url:
  "http://localhost:8099")` became `host.docker.internal:8099` in compose and
  the job reached the host mock.

What was missing or sharp:

- **#69.** `check` no longer reports A106 on this layout, but it prints
  `W050 operation rate/ping has no body in impl/` for the Go bodies even
  though `build` finds them and `run` serves them. The example is `done`;
  the warning is noise.
- **#72.** A `datetime` in a typed OLAP `where` is sent as ISO with `T/Z`;
  ClickHouse rejects it as a `DateTime64(3)` query parameter. The workaround
  in `impl/Api/usageSummary.mjs` and `settlePeriod.mjs` converts to
  `YYYY-MM-DD HH:MM:SS.mmm` first.
- **#73.** `build` writes `clickhouse/schema.sql` but `run` does not apply
  it, and compose does not publish 8123 for `arcod migrate --olap-url`. A
  fresh volume answers 503 until the smoke applies the file by hand.
- **#74.** An `impl` body top-level name can collide with a runtime internal:
  `const METRICS` in `recordUsage.mjs` built fine and crashed the service with
  `Identifier 'METRICS' has already been declared`. Renamed to
  `USAGE_METRICS`; the check cannot see this class of collision.
- **#39 (known).** All Node bodies still share one module namespace: a helper
  used by two bodies had to be renamed per file (`chTimeSummary`,
  `chTimeSettle`) after `check` reported `A093`.
- **#70 (known).** A record field `status: '...'` in a body literal is read as
  an HTTP outcome name. Statuses are assigned after the literal.
- **#56 (fixed, used).** The second POST of a create really answers 200 with
  `status: created 201, existed 200`; no workaround needed.

## Обновление 18.12.2026

Закрыты и проверены в текущем Arcod: #69 (W050 на Go-телах больше не шумит),
#70 (A097 на доменных `status`), #71 (Python-job), #72 (datetime в OLAP `where`
уходит корректно), #73 (`run` применяет `clickhouse/schema.sql`), #74/#39
(коллизии top-level имён и общий `impl/lib/*.mjs`).

# 055 — Sample Lab: three runtimes on one contract

A small clinical-lab system: a clinic registers a sample, a **Go** worker
compares the value with the reference range and publishes the result, the
**Node** edge closes the order and writes the report, and the same Node
consumer asks a **Python** service for the invoice; Python prices the test,
applies the plan's coverage, keeps the invoice in redis and publishes it back
for a second Node consumer that mails the patient.

The point is not the domain. It is one module with `language: node`,
`language: go` and `language: python` where each runtime owns a step and the
only shared surface is the contract plus the redis wire format.

## Components

```
clinic ──POST /v1/samples──▶ Api (node) ──sql──▶ Postgres
                               │                 ▲
                               │ queue "sample"   │
                               ▼                 │
                         Analyzer (go) ──kv──▶ Redis
                               │                 ▲
                               │ queue "result"   │
                               ▼                 │
                         Api.onResult ──report bytes──▶ MinIO
                               │
                               │ HTTP BillingApi.quote
                               ▼
                         Billing (python) ──kv──▶ Redis
                               │
                               │ queue "invoice"
                               ▼
                         Api.onInvoice ──mail──▶ Mailpit
```

| Component | Provider / runtime |
|---|---|
| `Api` | `language: node` (default emitter) |
| `Analyzer` | `language: go` (port-kit) |
| `Billing` | `language: python` (stdlib slice) |
| orders | `sql` → Postgres 16 |
| queue `sample`, `result`, `invoice` | `queue` → Redis 7 |
| cross-language analysis / invoice records | `kv` → same Redis |
| report bytes | `blob` → MinIO |
| patient letter | `mail` → Mailpit |
| Node → Python call | external service + `endpoint` |

Four external systems (Postgres, Redis, MinIO, Mailpit) and three runtimes;
two Node consumers and one Go consumer run behind the edge.

## API

| Method | Route | Who | What |
|---|---|---|---|
| POST | `/v1/samples` | Api (node) | register; 201 first time, 200 for the same `clientRef` |
| GET | `/v1/samples/:id` | Api | row + analysis (Go) + invoice (Python), absent parts null |
| GET | `/v1/samples` | Api | keyset page, optional `?status=` |
| GET | `/v1/samples/:id/report` | Api | `text/plain` byte download from S3 |
| POST | `/v1/billing/quote` | Billing (python) | price a sample, idempotent per sample id, 200 |
| GET | `/v1/analyzer/ping` | Analyzer (go) | liveness of the Go runtime |

Topics: `sample` (Node → Go), `result` (Go → Node), `invoice`
(Python → Node). This is the concrete cross-language test: the payloads are
written and read by three different emitters.

## What the scenario proves

1. **Idempotent registration.** A repeated `clientRef` answers 200 with the
   same row; `unique Sample.clientRef` and the find-first body agree.
2. **Node → Go hand-off.** The Go body reads `sampleId/testCode/value`, keeps
   the analysis under `msg:analysis:<id>` and publishes `result` with the
   Node envelope, so the Node job sees the payload without a bridge.
3. **Go → Node hand-off.** `onResult` reads the Go-written record from redis,
   writes a real report object, calls Python and stores the invoice id.
4. **Node → Python call.** `io.remote('BillingApi', 'quote', ...)` goes over
   HTTP to the Python container; the route and types come from the contract.
5. **Python → Node event.** Python stores the invoice in redis
   (`msg:invoice:<sampleId>`) and publishes `invoice`; `onInvoice` mails the
   patient through Mailpit.
6. **Idempotency across retries.** A retried `onResult` reuses the Python
   invoice (same id) and does not send a second letter.

Flags are reference-range decisions: `GLU` 3.9–5.6, `HGB` 120–170,
`TSH` 0.4–4.0; the report carries the range the Go worker decided, so the
edge never re-implements it.

## Run

```bash
cd 055-sample-lab
arcod check            # known A106 on this layout, see below
arcod build --impl
arcod run --impl --port 8095
./smoke.sh
arcod run --down --impl   # or: docker compose -f .arcod/build/docker-compose.yml down -v
```

`smoke.sh` builds, starts the three containers plus Postgres, Redis, MinIO and
Mailpit, then drives the whole chain over HTTP (registration, analysis, report
bytes, invoice, letter, idempotent replay, validation) and prints `PASS`.

## Experience with Arc

What worked well:

- **One contract, three emitters.** `build --impl` produced `service/`,
  `service-analyzer/` and `service-billing/` from one `main.arc`; ports,
  env, migrations and the compose file were generated for all three. No
  hand-written glue.
- **The redis wire is real.** Node's `io.set`/`io.get`, Go's
  `io.KV.Set` (with the explicit `msg:` key) and Python's `io.get/set` read
  each other's records: the Go analysis is readable from the Node edge, and the
  Python invoice is readable from both the Node job and `GET /v1/samples/:id`.
- **Queues cross languages.** The Node envelope published by `queuePublish`
  is what the Go consumer and the Python publisher both speak; a Go message
  reaches a Node job unchanged.
- **The narrow Go kit was enough.** kv + queue + a job was exactly the worker
  shape; the build spliced the body into `ops.go` with the imports it named.
- **Python without pip.** A python service that uses only kv/queue/ids builds a
  `python:3.12-slim` image with no package install — the whole facade is
  stdlib.

What was missing or rough:

- **`arcod check` cannot pass a mixed-language module (issue #69).** Any body
  in a module whose services have more than one language is reported as a
  flat `impl/<op>.mjs` (A106) even when the files sit at
  `impl/Api/createSample.mjs`, `impl/Analyzer/analyze.go`,
  `impl/Billing/quote.py`. `build --impl` and `run --impl` accept the same
  layout and the system below runs; only the gate says no. The check also
  reports the Go/Python bodies as missing (W050) for the same reason.
- **A097 reads every `status: 'literal'` in a body as an outcome.** A record
  field named `status` with a domain value (`registered`) is reported as an
  undeclared HTTP outcome; the body has to assign the field after the literal
  to get past the gate. Filed as issue #70.
- **Python services cannot own a job/consumer.** The emitter refuses a job, so
  the Python step must be called synchronously; a Python consumer would have
  been the natural owner of `result` here. Filed as issue #71.
- **Go SQL is a kv facade, not entity CRUD.** A Go service bound to postgres
  gets `io.StoreGet/Set` and raw `PG.Query`, but no `find`/`insert` on
  entities (#117), so the worker cannot read the order row and must take
  everything it needs from the event payload. This shapes the contract: the
  analysis event has to carry `testCode` and `value`.
- **No multi-module composition (#126).** A mixed module loses `check`; splitting
  the runtimes into three modules would require a hand-written compose and
  would still collide on one `arcod_migrations` table. There is no supported
  "these modules are one system" topology.

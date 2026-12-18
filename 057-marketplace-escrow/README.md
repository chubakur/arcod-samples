# 057 — Marketplace escrow: money held, split in Go, statement in Python

A marketplace where the platform holds the buyer's money until the seller
delivers. A buyer pays; a **Node** consumer charges the processor; a **Go**
consumer splits the amount into commission and seller payout; a second Node
consumer records the ledger, asks a **Python** service for the statement bytes,
stores them in S3, pays the seller and mails both sides. Arbitration can refund
the payout, reversing it in the ledger and at the processor.

## Components

```
client ──POST /orders──▶ Api (node) ──sql──▶ Postgres (sellers, offers, orders,
                             │                       disputes, ledger, payouts)
                             │ queue "charge"
                             ▼
                        charge (node) ──HTTP──▶ Payments mock
                             │ paid                        (503 on the first try)
                             │ queue "settle"
                             ▼
                        Settlement (go) ──kv marker──▶ Redis settle:<order>
                             │ queue "payouts" {feeCents, payoutCents}
                             ▼
                        recordSettlement (node)
                             │  ├─ ledger rows (deterministic ids)
                             │  ├─ HTTP ──▶ Statements (python) ──▶ text
                             │  ├─ S3 statement bytes
                             │  ├─ HTTP ──▶ Payments mock (payout, idempotent)
                             │  └─ mail ──▶ Mailpit (buyer receipt, seller payout)
                             ▼
client ──POST /orders/:id/dispute──▶ Api ──roles: admin──▶ resolveDispute
                                                          └─ refund ──▶ ledger reversal
```

| Component | Provider / runtime |
|---|---|
| `Api` edge, `charge` and `recordSettlement` consumers | `language: node` (default emitter) |
| `Settlement` (`settle` job, `quote`, `ping`) | `language: go` (port-kit, queue consumer) |
| `Statements` (`render`) | `language: python` (stdlib slice) |
| sellers, offers, orders, disputes, ledger, payouts | `sql` → Postgres 16 |
| topics `charge`, `settle`, `payouts`; Go one-shot markers | `queue` / `kv` → Redis 7 |
| statement bytes | `blob` → MinIO (moto) |
| sign-in, realm role `admin` | `identity` → Keycloak 26 |
| receipts, payout and arbitration letters | `mail` → Mailpit |
| card charge, payout, refund | external service `Payments` → host mock on 8093 |

Six external systems: Keycloak, Postgres, Redis, S3, Mailpit and the payment
processor. Three runtimes and three consumers in one module.

## API

| Method | Route | Who | What |
|---|---|---|---|
| POST | `/v1/sellers` | Api | seller profile; one per identity, duplicate 409 |
| GET | `/v1/sellers/me` | Api | the caller's seller profile |
| POST | `/v1/offers` | Api | list an offer; only a seller, 401/403 otherwise |
| GET | `/v1/offers?sellerId=` | Api | public shelf of offers with a unit left |
| POST | `/v1/orders` | Api | buy one unit; 201 first, 200 for the same `clientOrderId` |
| GET | `/v1/orders/:orderId` | Api | buyer, seller of the order or admin |
| GET | `/v1/orders/:orderId/ledger` | Api | fee, payout and refund entries |
| GET | `/v1/orders/:orderId/statement` | Api | `text/plain` statement from S3 |
| POST | `/v1/orders/:orderId/dispute` | Api | buyer, once, on a settled order |
| POST | `/v1/disputes/:disputeId/resolve` | Api | admin only; `refund` reverses the payout |
| POST | `/v1/orders/:orderId/resettle` | Api | admin replay of the settlement message |
| GET | `/v1/dead` | Api | dead letters of the three topics |
| GET | `/v1/settlement/ping` | Settlement (go) | liveness of the Go runtime |
| POST | `/v1/settlement/quote` | Settlement (go) | the same integer split, no queue |
| POST | `/v1/render` | Statements (python) | statement text layout |

Topics: `charge` (Api → charge), `settle` (charge → Go), `payouts`
(Go → recordSettlement).

## What the scenario proves

1. **Escrow state machine.** `pending_payment → paid → settled`; a dispute moves
   a settled order to `disputed`, arbitration to `refunded`. A replay of the
   create POST answers 200 with the same order, not a second unit.
2. **Guarded stock.** One `updateWhere` carries `stock > 0` and both steps
   (`stock -1`, `sold +1`), so two buyers cannot take the same unit; the third
   call on a stock of two is 409 and the sold-out offer leaves the public shelf.
3. **Go consumer, not a calculator.** `charge` publishes to `settle`; the Go
   service reads the message, computes 10% (or 5% on `pro`) in integer cents,
   writes a one-shot marker in Redis and publishes the split back. A direct
   `POST /v1/settlement/quote` returns the same numbers.
4. **Idempotency across languages.** `resettle` republishes the exact message:
   the Go marker stops the second pass, and even a crash between publish and
   marker leaves deterministic ledger ids (`<orderId>:fee`, `<orderId>:payout`)
   and a unique payout row as the second line of defence. The processor
   deduplicates payouts by order id.
5. **Three runtimes in one contract.** Go prices, Python lays out the
   statement, Node stores the bytes and reads them back with
   `content-type: text/plain`; no handwritten glue or client code.
6. **Roles.** `roles: admin` in the service vocabulary plus `roles: admin` on
   the arbitration operation: a seller gets 403, and the Keycloak realm role
   `admin` gets 201.
7. **Mail.** Buyer receipt, seller payout letter and arbitration outcome, each
   from the consumer that owns the step.
8. **Isolation.** A foreign buyer reading someone else's order is 403; the
   seller of the order reads it and its ledger.

## Run

```bash
cd 057-marketplace-escrow
arcod check                 # 0 errors; W050 on Go bodies is the known warning
arcod build --impl --port 8090
arcod run --impl --port 8090
./smoke.sh                  # builds, starts, drives the chain, prints PASS
arcod run --down --impl     # or: docker compose -f .arcod/build/docker-compose.yml down -v
```

`smoke.sh` starts the payment mock on the host port 8093 (charge, payout,
refund) and tears the stack down afterwards. The Go service listens on 8091 and
the Python one on 8092.

## Experience with Arc

What worked well:

- **A Go job consumer is real.** `job settle(...) { on: events.settle }` in a
  `language: go` service produced `consumeSettle` in `main.go`, the envelope
  mapping, the retry/backoff and the dead-letter write, and the Node publisher
  on the other side needed nothing special. The Go service also publishes back
  (`io.QueuePublish`), so the chain crosses runtimes twice.
- **One contract, three emitters.** `build --impl` wrote `service/`,
  `service-settlement/` and `service-statements/` with routes, ports, env,
  migrations and compose entries from one `main.arc`.
- **Guarded counter.** `io.updateWhere(..., { status: active, stock: { gt: 0 } },
  { stock: { inc: -1 }, sold: { inc: 1 } })` is one statement with the condition
  and both steps; the sold-out path is a real 409, not a read-then-write race.
- **Roles from the token.** A service-level `roles: admin` vocabulary plus a
  `roles: admin` clause on the operation mapped to the Keycloak realm role; the
  body never checks a role, and `io.actor().admin` stays available for
  ownership logic.
- **Bytes and mail.** `blobPutBytes/blobGetBytes` delivered a real
  `text/plain` download with `content-disposition`; `mailSend` reached Mailpit.
- **Two 2xx outcomes.** `status: created 201, existed 200` and
  `{ result, status: "existed" }` answered 201 then 200 with the same order.
- **Endpoint rewrite.** `bind Payments -> endpoint(url: "http://localhost:8093")`
  became `host.docker.internal:8093` in compose; the consumer reached the mock.

What was missing or sharp:

- **#70.** `check` read any `status: 'active'` literal in `placeOrder` as an
  HTTP outcome name (A097), including the `where` object of `updateWhere` and
  the order record. The body had to name the values through constants / assign
  the domain status after the literal. A natural first version does not compile.
- **#69.** `check` prints `W050 operation ping/quote/settle has no body in impl/`
  for the Go bodies (a job included) even though `build` splices them and the
  consumer serves the topic. It is a warning, not an error, but it teaches
  people to ignore W050 in mixed-language modules.
- **#69 (A106).** Bodies at `impl/<op>.mjs` in a three-language module fail with
  A106 — the documented layout for a single-language module. Moving all Node
  bodies under `impl/Api/` fixed it; no hint said which extension the service
  expected.
- **#75.** `build --impl` writes `migrations-service-settlement/` with the whole
  SQL changelog for the Go service, which has no `sql` store and whose
  Dockerfile copies no migrations directory. Dead files that suggest a schema
  the service cannot use.
- **shell trap, not Arc:** a `"$(...)"` test with escaped JSON inline mangles the
  body in this environment; the smoke assigns the JSON to a variable first.

Known limits of the example: the payment mock is a host process, not a real
processor; `mail` is at-most-once per call, so a crash between send and the
`mailedAt` write can duplicate a letter (the ledger cannot duplicate); refunds
reverse the seller payout but do not re-charge the buyer.

## Обновление 18.12.2026

Закрыты и проверены: #69 (A106/W050 на смешанном модуле), #70 (A097 на
литералах домена), #71 (Python-job), #75 (пустой `migrations-service-*` больше
не пишется).

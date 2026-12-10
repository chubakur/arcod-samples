# 087 — Virtual power plant: metering, dispatch and imbalance settlement

An operator aggregates batteries and flexible loads into one virtual power
plant. Each site is onboarded with a sealed day-ahead nomination (24 hourly
setpoints in S3) and one meter key, and the row keeps only the key's sha256.
A meter pushes readings into an hourly window; **Go** sums them in one raw
Redis counter, freezes the snapshot in S3, appends the hour to ClickHouse and
reports the close. **Python** reads the snapshot and the nomination, prices the
imbalance (a shortfall is bought at 1.5× the tariff, a surplus sold at 0.8×),
calls the grid operator over HTTP, writes the settlement CSV and answers with
the priced event. **Node** is the door, the only SQL writer, the settlement
book, the mailer, and the operator's live board.

Dispatches are the other half: a setpoint goes to the site agent through the
queue, the board hears it live over a websocket, and a delayed message expires
the command when nobody acks it. A key of another site cannot ack it.

Seven external systems, three runtimes, four jobs, one chain that crosses all
three languages twice.

## Components

| Component | Runtime | Role | Provider(s) |
|---|---|---|---|
| `Api` | Node | HTTP door; sites, windows, settlements, commands; the only SQL writer; mail; live board; three jobs | `postgres` (sql), `redis` (queue + stream), `s3` (blob), `keycloak` (identity), `hash` (local), `mailpit` (mail), `clickhouse` (olap read), `local` (ids) |
| `Tracker` | Go | consumer on `telemetry`: claims a reading, moves the window counter, writes the S3 snapshot, appends `TelemetryHour` to ClickHouse, reports `window_closed` | `redis` (queue + kv), `s3` (blob), `clickhouse` (olap write) |
| `Settler` | Python | consumer on `settle_requested`: reads snapshot + plan, prices the imbalance, calls the grid operator, writes the CSV, reports `settled` | `redis` (queue), `s3` (blob), grid operator (endpoint) |

External systems in `.arcod/build/docker-compose.yml`: **PostgreSQL**,
**Redis** (queue, kv and the websocket stream), **MinIO/S3**, **Keycloak**,
**Mailpit**, **ClickHouse**, plus the **grid operator mock** on the host
(`mocks/grid.mjs`, port 9098). Seven, plus the three service containers.

## Flow

```
operator ──POST /v1/sites──> Api ── plans/<site>.json (24 setpoints, sealed) ──> S3
                                  │ sha256(siteKey) in the row, key answered once
                                  └── Site(active) ──> Postgres

operator ──POST /v1/sites/:id/windows {hour}──> Api
                                  │ planKw = plan[hour] (from S3)
                                  └── Window(open, unique siteId+hour)

meter ──POST /v1/telemetry {windowId, wh, last} + x-site-key──> Api
                                  │ digest(key) == Site.keyHash, else 401
                                  └── telemetry {readingId, windowId, …} ──> Redis

Tracker (Go) <── telemetry
   │ KV.Claim("read:"+readingId, 1h)       one reading, once
   │ KV.Incr("meter:"+windowId, wh)        the window counter
   │ KV.Incr("reads:"+windowId, 1)
   │ last: KV.Claim("closed:"+windowId)    the close, once
   │       blobPut windows/<id>.json       the snapshot
   │       OlapAppend TelemetryHour        idempotencyKey = windowId
   └── window_closed ──> Api.applyWindowClosed
                          │ Window(closed, totals, snapshotKey)
                          │ Settlement(pricing) + settle_requested
                          └──> Settler (Python)
                                 │ blobGet snapshot + plans/<site>.json
                                 │ metered - planned → signed cents
                                 │ io.remote Grid.imbalance
                                 │ blobPut settlements/<id>.csv
                                 └── settled ──> Api.applySettled
                                                   │ Settlement(ready), Window(settled)
                                                   │ mail to the site owner
                                                   └── live publish board

operator ──POST /v1/sites/:id/dispatch──> Api ── Command(issued)
                                            │ publish dispatch ──> site agent
                                            │ publishLater command_timeout (4s)
                                            └── live publish board
site agent ──POST /v1/commands/:id/ack + x-site-key──> Api
                                            │ key of another site: 404
                                            └── Command(acked), live publish board
timeout ──> Api.expireCommand: still issued → expired, live publish board
```

The window counter is one bare Redis integer, not a table: Go moves it with
`KV.Incr` and reads it back with `KV.Counter`, and the same key would be
`io.counter(...)` in Node or Python. Two retry guards are `SET NX` claims on
the raw key space (`read:<readingId>`, `closed:<windowId>`), so a redelivered
message cannot move the meter or close the window twice. The settlement is
idempotent in SQL: `Settlement.windowId` is unique and `applySettled` skips a
row that is already `ready`.

## API

| Method | Route | Caller | What it does |
|---|---|---|---|
| GET | `/v1/ping` | — | liveness (Node, Go, Python) |
| POST | `/v1/sites` | operator | onboards a site, seals the plan in S3, answers the meter key once (201, 409 on a repeated code) |
| GET | `/v1/sites` | operator | fleet list; the key digest is never in the answer |
| POST | `/v1/sites/:siteId/windows` | operator | opens one hour against the nomination (201, 409 on a repeated hour) |
| POST | `/v1/telemetry` | site key | one reading; `last: true` closes the window (202, 401 for a wrong key, 409 after the close) |
| GET | `/v1/windows/:windowId` | operator | window state and totals |
| GET | `/v1/windows/:windowId/settlement` | operator | the settlement row of that window |
| POST | `/v1/sites/:siteId/dispatch` | operator | queues a setpoint, arms the ack deadline (202) |
| POST | `/v1/commands/:commandId/ack` | site key | confirms the setpoint; another site's key is 404 |
| GET | `/v1/commands/:commandId` | operator | command phase (`issued`, `acked`, `expired`) |
| GET | `/v1/settlements/:settlementId` | operator | priced settlement |
| GET | `/v1/settlements/:settlementId/csv` | operator | the CSV from S3, `text/csv` |
| GET | `/v1/board` | operator | fleet counters plus the Wh Go appended to ClickHouse |
| WS | `/ws?topic=board` | operator | live dispatch/ack/expiry/settlement events |

## Run

```sh
arcod check
arcod build --impl --port 8097
arcod run --impl --port 8097      # Api :8097, Tracker :8098, Settler :8099
./smoke.sh                        # builds, runs, checks, tears down, prints PASS
arcod run --down --impl
```

The smoke starts the grid mock itself; for a manual run start
`node mocks/grid.mjs 9098` first. `smoke.sh` honours `ARCOD_JS` to build with a
specific compiler checkout (`ARCOD_JS=/path/to/arcod/bin/arcod.mjs ./smoke.sh`).

Keycloak users (password = login): `ops` (operator), `agent` (no operator
role — a valid session that every operator route refuses with 403). Site
agents do not use Keycloak at all: their key travels in `x-site-key`.

## What the smoke proves

An anonymous board is 401, an agent token is 403 on the board and on
`registerSite`. The operator onboards `BAT-1` (120 kW, 20 ¢/kWh) and gets
`siteKey` exactly once; the answer and the list carry no key digest; a repeated
code is 409. Hour 3 opens with `planKw = 5` and a second window for the same
hour is 409. A wrong meter key is 401; three readings (1000, 1500, 500 Wh,
the last one closing) are 202, and a reading after the close is 409.

Go freezes the snapshot `windows/<id>.json` with `totalWh = 3000`,
`readings = 3`. Python prices it against the 5000 Wh nomination:
`imbalanceWh = -2000`, `amountCents = 60` (2 kWh × 20 ¢ × 1.5), and the grid
mock records exactly one call with `-2000 Wh` and `60 ¢`, answering
`GRID-0001`. The settlement is `ready`; the CSV downloads with `text/csv` and
the 60-cent row; the owner receives one `Settlement` letter. A second site's
key cannot ack the first site's command (404); the right key acks it
(`phase = acked`, note kept). An unacked command flips to `expired` after the
4-second delayed guard. The operator websocket receives the dispatch event,
and `GET /v1/board` reads Go's ClickHouse row back as `meteredWh = 3000`.

`check` is clean (0 errors, 16 W012 "no examples"); `build --impl` compiles the
Go body and the Python body inside their images; the smoke ends with `PASS`.

## Experience with Arc

- **A machine key is a capability the language does not model — and it still
  fits.** `request().headers['x-site-key']` plus `io.digest('sha256', key)`
  gives a site its own credential without a realm user; the row holds the
  digest, the answer carries the key once. `roles:` stays for humans.
- **One raw counter, three languages.** Go's `KV.Incr` / `KV.Counter` and
  `KV.Claim` are the same Redis keys Node's `io.counter` and Python's
  `io.counter` move. The window sum needs no table, no lock, no read-modify-write.
- **`KV.Claim` is the idempotency primitive this chain needed.** One `SET NX`
  per reading, one per close: an at-least-once retry cannot double-count a
  meter. It is also the reason the reading id must travel in the payload —
  see the second issue below.
- **Go writes ClickHouse, Node reads it.** `io.OlapAppend` with
  `IdempotencyKey: windowId` and `olapSelect` with a `sum` metric agree on the
  same table and the same `DateTime64` text; the board's `meteredWh` is the
  Go row, not a counter in SQL.
- **`publishLater` is a real ack deadline.** Four seconds in the demo, minutes
  in a fleet: no timer table, no sweeper, and `expireCommand` is idempotent
  (an acked command is left alone).
- **`canJoin` on a role** is the whole websocket policy: `roles: operator` on
  the op, one `includes('operator')` in the body, and an agent token gets 403
  before the upgrade.
- **Python's `io.remote` from a consumer works** (#131): the grid URL reaches
  the Settler container, a non-2xx raises, and the queue retries instead of
  booking a settlement the grid never accepted.
- **The job parameters *are* the message type.** This is the one place the
  model bit: a field the publisher sends but the job does not declare is
  invisible to the body, and a defensive `if (!id) return {ok:false}` acks the
  message with no trace. `check` cannot see it because a topic has no type
  (#140). The example declares `readingId` in the job and claims it.
- **Node sees `io.messageId`, Go and Python do not** (#142). The dedupe key is
  therefore a payload field written by Node and trusted by Go — a convention,
  not the broker's identity.

## README «Чего не хватило» → issue

| Item | Issue |
|---|---|
| Queue: a topic has no type. A payload field the job does not declare is dropped, a body that then takes a default acks the message, and neither `check` nor the runtime says a word (the window never closed with no log line) | [#140](https://github.com/chubakur/arcod/issues/140) (new) |
| Kit parity: `io.messageId` exists in a Node job body; Go and Python bodies cannot see the delivery identity, so an idempotent consumer must invent a payload field (this example's `readingId`) | [#142](https://github.com/chubakur/arcod/issues/142) (new; #141 is the duplicate GitHub created on a 504) |

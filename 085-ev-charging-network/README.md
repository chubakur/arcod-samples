# 085 — EV charging network with roaming

An operator runs charging stations; drivers authorize through a roaming hub,
charge, and stop. The meter delta is audited by **Go** from the S3 manifest,
the partner posts a charge detail record (CDR) that **Python** matches against
the station's closed sessions, and the monthly operator statement is built by
Python from the same manifests. **Node** is the door and the only SQL writer.

The point is a system, not a service plus a cache: seven external systems,
six queue jobs (three runtimes), a conditional SQL take instead of a read-then-
write, ClickHouse as the operational read model, and two independent consumers
of the same S3 objects.

## Components

| Component | Runtime | Role | Provider(s) |
|---|---|---|---|
| `Api` | Node | HTTP door; stations, sessions, CDRs, invoices; the only SQL writer; mail; the ClickHouse row; three jobs | `postgres` (sql), `redis` (queue), `s3` (blob), `keycloak` (identity), `mailpit` (mail), `clickhouse` (olap), `local` (ids), `endpoint` (Roaming) |
| `Auditor` | Go | consumer on `session_stopped`: reads the manifest bytes, checks the meter delta against power × time, writes an audit object | `redis` (queue + kv), `s3` (blob) |
| `Settler` | Python | consumer on `cdr_received`: matches a roaming CDR to the closest session; consumer on `settlement_requested`: builds the operator CSV from the manifests | `redis` (queue), `s3` (blob) |
| `Roaming` mock | Node (host) | OCPI-ish driver authorization; `ROAM-NO` is refused with 403 so the door's declared `Forbidden` is observable | `endpoint` |

External systems in `.arcod/build/docker-compose.yml`: **PostgreSQL**, **Redis**
(queue and kv), **MinIO/S3**, **Keycloak**, **Mailpit**, **ClickHouse**, and the
**Roaming** mock on the host. Seven, plus the three service containers.

## Flow

```
driver ──POST /v1/sessions──> Api ── Roaming.authorize ──> hub
                               │ 403 -> Forbidden, no row, no claim
                               │ conditional UPDATE Station{available}->{charging}
                               └── Session(status=active) ──> Postgres

driver ──POST /v1/sessions/:id/stop──> Api
                               │ meterEnd - meterStart = Wh; price = Wh * cents/kWh
                               │ Station -> available; Session -> completed
                               │ manifest ──> S3/sessions/<id>.json
                               │ EnergyEvent ──> ClickHouse
                               └── session_stopped ──> Redis queue
                                                        │
                                      Auditor (Go) <────┘
                                         │ BlobGetBytes(manifest), meter delta,
                                         │ power x time ceiling (15-min floor)
                                         │ audit ──> S3/audits/<id>.json
                                         └── session_audited ──> Api.applyAudit
                                                                  │ pass -> settled + receipt
                                                                  └ review + mail

partner ──POST /v1/roaming/cdrs──> Api ── Cdr(status=pending) ──> Postgres
                                     │ candidate manifests of the station
                                     └── cdr_received ──> Settler.matchCdr (Python)
                                                            │ closest Wh, amount within 2c
                                                            └── cdr_result ──> Api.applyCdr
                                                                               │ matched/disputed + mail

operator ──POST /v1/settlements──> Api ── Invoice(status=building)
                                     │ own completed/settled sessions of the period
                                     └── settlement_requested ──> Settler.buildStatement
                                                                   │ reads manifests, CSV
                                                                   │ S3/statements/<op>/<period>-<id>.csv
                                                                   └── statement_ready ──> Api.finishStatement
                                                                                            │ issued + mail
```

The station take is one conditional `updateWhere`, not a read followed by an
update and not a kv claim: two drivers racing for the same connector cannot
both move it from `available` to `charging`.

## API

| Method | Path | Auth | What |
|---|---|---|---|
| `GET` | `/v1/ping` | — | liveness |
| `POST` | `/v1/stations` | operator | register a station (power, integer cents/kWh, connector) |
| `GET` | `/v1/stations` | public | station list, status and tariff |
| `POST` | `/v1/sessions` | driver | start after hub authorization; busy station is 409 |
| `POST` | `/v1/sessions/:id/stop` | owner | close the meter, price, write the manifest, append ClickHouse |
| `GET` | `/v1/sessions/:id` | owner or operator | the row, audit verdict and notes |
| `POST` | `/v1/roaming/cdrs` | partner | post a CDR; duplicate external id is 409 |
| `GET` | `/v1/roaming/cdrs` | operator | CDR list with matched/disputed status |
| `POST` | `/v1/settlements` | operator | start a monthly statement (202) |
| `GET` | `/v1/invoices/:id` | operator | invoice totals and CSV key |
| `GET` | `/v1/analytics?period=` | operator | ClickHouse: sessions, Wh, cents |
| `GET` | `/v1/stats` | operator | SQL counts and total Wh |

Roles come from the token (`realm_access.roles`): `operator` and `partner` are
realm roles in `realm.json`; a driver is any authenticated user, and the driver
identity itself comes from the roaming hub, not from the token.

## Run

```bash
arcod check
arcod build --impl --port 8095
node mocks/roaming.mjs 9098 &        # host port for the hub mock
arcod run --impl --port 8095         # Api 8095, Auditor 8096, Settler 8097
./smoke.sh                           # PASS
```

The mock listens on `host.docker.internal:9098`; the compose emitter puts
`ROAMING_URL` into all three services, so Node calls the hub from its container.

Stop with `arcod run --down --impl` or
`docker compose -f .arcod/build/docker-compose.yml down -v`.

## What the smoke proves

* an anonymous start is 401; a second driver on a busy connector is 409; an
  unknown hub token is 403 and leaves no state behind;
* station A moves `available → charging → available`;
* 1000 → 4800 Wh is 3800 Wh at 25 c/kWh = 95 cents, computed in the stop path;
* Go reads the manifest, the meter delta is within the ceiling, the session is
  `settled`, and exactly one receipt mail is sent;
* the session is owner-only: the driver is 200, a stranger is 403;
* the partner's `OCPI-1` (3800 Wh, 95 c) is `matched`, a duplicate external id
  is 409, and `OCPI-2` (900 Wh) is `disputed` with a named difference;
* Python builds the statement from the manifests: 1 session, 3800 Wh, 95 cents,
  a CSV key, and one statement mail;
* ClickHouse answers the same 1 / 3800 / 95 for the period;
* a 199000 Wh meter jump on an 11 kW station is `review` ("energy exceeds
  power x time"), not settled, and mails the review notice;
* `stats` is 403 for a driver and 200 for the operator, with 2 sessions and
  202800 Wh in SQL.

## Experience with Arc

Worked well:

* `updateWhere(Station, {id, status: 'available'}, {status: 'charging'})` is a
  real compare-and-set on SQL: the station is taken exactly once and the stop
  path releases it with a plain `update`, without a lock table.
* `datetime?` on a record is a nullable column and reads back as `null`, so an
  active session has no fake end time; `endedAt: null` on insert is accepted.
* A `list<string>` parameter in a Python job arrives as a JSON list; the same
  manifests can feed two independent consumers (Go audit, Python statement).
* `io.blobGet` / `io.blobPut` and `csv.writer` over a local sink work in
  Python; `text/csv; charset=utf-8` is accepted (#81 stays fixed).
* `io.remote` returns `{status, body}` on a 403 instead of throwing, so the
  hub's denial is a declared `Forbidden` (#86 stays fixed).
* `io.olapAppend` from Node and `olapSelect` with `count distinct` / `sum` over
  a `DateTime64` order key agree with the SQL row.
* The Go job publishes with `QueuePublish` and increments `KV.Incr`; Python's
  `io.publish` reaches the same queue topic; no adapter per language.

Gaps this example ran into:

1. **A kv claim has no release.** `io.claim` writes the raw key while `io.del`
   writes `msg:`; the first version claimed the connector before asking the
   hub, and a denied driver held it for the 2-hour TTL (the next valid start
   was 409). `check` was clean. The example switched to `updateWhere` and keeps
   no claim. See issue **#135**.
2. **The Go kit docs show `io.QueuePublish(topic, message)` as a statement, but
   it returns `(id, error)`.** Copying the documented form failed the Go image
   build with `assignment mismatch: 1 variable but io.QueuePublish returns 2
   values`; the working form is `if _, err := ...`. See issue **#136**.
3. **Nothing else blocked the example.** Optional datetime, conditional
   `updateWhere`, ClickHouse aggregation, the Python CSV sink and the
   cross-runtime queue all behaved as documented.

### README «Чего не хватило» → issue

| Item | Issue |
|---|---|
| A kv claim cannot be released: `io.claim` writes the raw key, `io.del` writes `msg:`; a denied driver holds the connector for the whole TTL | #135 (new) |
| Go docs show `io.QueuePublish(topic, message)` as a statement, but the function returns `(id, error)`; the documented form fails the build | #136 (new) |

# 084 — Municipal permit desk

A permit system for a city: a resident files a building, event or sign permit,
the fee desk prices it and opens an invoice at the city payment gateway, a site
inspector checks the evidence, and an approved permit lands in a public
registry. Three runtimes share the work: **Node** is the door and the only SQL
owner, **Python** prices the permit and calls the gateway, **Go** reads the
evidence objects byte-for-byte and runs the zoning checklist.

The point of the example is a system, not a service plus a cache: six external
systems, five queue jobs, two of them in another runtime, and a public
projection that is not the applicant's view.

## Components

| Component | Runtime | Role | Provider(s) |
|---|---|---|---|
| `Api` | Node | HTTP door, application/payment rows, evidence bytes, public registry, mail, the three Node jobs | `postgres` (sql), `redis` (queue), `s3` (blob), `keycloak` (identity), `mailpit` (mail), `local` (ids), `endpoint` (CityPay) |
| `FeeDesk` | Python | consumer on `application_submitted`: reads the snapshot from S3, prices it, opens the invoice at CityPay, writes the fee notice | `redis` (queue), `s3` (blob), `endpoint` (CityPay) |
| `Inspector` | Go | consumer on `permit_paid`: reads every evidence object, checks image magic and the zoning checklist, writes the report | `redis` (queue + kv), `s3` (blob) |
| `CityPay` mock | Node (host) | invoice/charge gateway; the first invoice per application answers 503 so the Python retry is observable | `endpoint` |

External systems in `.arcod/build/docker-compose.yml`: **PostgreSQL**, **Redis**
(queue and kv), **MinIO/S3**, **Keycloak**, **Mailpit**, and the **CityPay**
mock on the host. Six, plus the three service containers.

## Flow

```
resident ──apply──> Api ──row(status=submitted)──> Postgres
                     │ └── snapshot ──> S3/applications/<id>.json
                     │ └── permit_reminder (+3 s, delayed) ──> Redis queue
                     └── application_submitted ──> Redis queue
                                                      │
                              FeeDesk (Python) <──────┘
                                 │  reads S3 snapshot, prices the permit
                                 │  CityPay.invoice (503 once -> retry)
                                 │  fee notice ──> S3/fees/<id>.csv
                                 └── fee_assessed ──> Api.recordFee
                                                        │ status=awaiting_payment
resident ──evidence(PNG bytes, base64)──> Api ──> S3/evidence/<id>/<name>
resident ──pay──> Api ── CityPay.charge ──> Postgres payment row
                     └── permit_paid ──> Redis queue
                                             │
                              Inspector (Go) <┘
                                 │  BlobGetBytes per evidence key, magic check,
                                 │  checklist (area, zone, crowd plan)
                                 │  report ──> S3/reports/<id>.json
                                 └── inspection_done ──> Api.decidePermit
                                                        │ approved: permit number
                                                        │ rejected: findings
                                                        └── mail + public registry
```

Delayed messages (not a timer table): `permit_reminder` is published with
`queuePublishLater` at apply time and mails a resident whose permit is still
unpaid; the job is idempotent through `reminderSent`.

## API

| Method | Path | Auth | What |
|---|---|---|---|
| `GET` | `/v1/ping` | — | liveness |
| `POST` | `/v1/applications` | applicant | file a permit; duplicate open address is 409 |
| `POST` | `/v1/applications/:id/evidence` | owner | upload base64 bytes; stored byte-for-byte in S3 |
| `GET` | `/v1/applications/:id` | owner or staff | the row, including fee, permit and verdict |
| `POST` | `/v1/applications/:id/pay` | owner | capture at CityPay; 409 on a second payment |
| `GET` | `/v1/registry?zone=` | public | approved permits, newest first |
| `GET` | `/v1/registry/:permitNumber` | public | one approved permit |
| `GET` | `/v1/stats` | clerk/admin | totals and collected cents |

Roles come from the token (`realm_access.roles`); `clerk` is a realm role in
`realm.json`, so staff access is not a request field.

## Run

```bash
arcod check
arcod build --impl --port 8090
node mocks/citypay.mjs 9099 &        # host port for the vendor mock
arcod run --impl --port 8090         # Api 8090, FeeDesk 8091, Inspector 8092
./smoke.sh                           # PASS
```

The mock listens on `host.docker.internal:9099`; the compose emitter puts
`CITY_PAY_URL` into **all three** services, so Python calls the gateway from
its own container.

Stop with `arcod run --down --impl` or
`docker compose -f .arcod/build/docker-compose.yml down -v`.

## What the smoke proves

* anonymous apply is 401; the same address while open is 409;
* the fee is computed by Python (21900 cents for a 220 sqm residential
  building), the gateway answers 503 once and the job retries — no fee is
  silently lost;
* the delayed reminder mails exactly once;
* a 70-byte PNG travels through the bytes parameter and lands in S3 intact
  (`slice`, not base64-in-a-text-column);
* paying twice is 409; the receipt comes from the gateway;
* Go reads the object, the verdict is `pass`, Node issues `PM-2026-…`, and the
  public registry returns it without a token;
* a fake PNG under `image/png` is caught by the magic check, the crowd rule
  fires on a 600 sqm event, and the permit is `rejected` with named findings;
* `stats` is 403 for an applicant and 200 for a clerk, with 45900 cents
  collected.

## Experience with Arc

Worked well:

* `bytes(min: 1, max: 2mb)` on an operation is a real upload path: the body
  receives base64 text, `Buffer.from(..., 'base64')` decodes it and
  `blobPutBytes` keeps 70 bytes as 70 bytes.
* A Python consumer can call an external service from its own container now:
  `io.remote('CityPay', 'invoice', …)` returns `{ status, body }` and the
  endpoint URL reaches `service-fee-desk` (the fix for #131).
* Go reads S3 byte-for-byte with `BlobGetBytes` and publishes with
  `QueuePublish`; the same Redis queue and event names are spoken by Node,
  Python and Go without adapters.
* `public op` plus a `list<RegistryEntry>` response is a clean public
  projection: no token, no owner filter, and the same SQL store.
* Roles from Keycloak reach the body as `actor.roles`, so `clerk` is checked
  in one line and `stats` answers 403 to an applicant before SQL runs.
* `queuePublishLater` survives the process: the reminder is a delayed message,
  not a timer row.

Gaps this example ran into:

1. **A second SQL service on the same base is now a hard `check` error.**
   The new A141 names tables whose DDL differs between two services. That is
   correct for safety, but it also rejects modules that ran before: our own
   `081-customs-clearance` and `082-crew-rotation` now report A141 and
   `build --impl` refuses to run. There is no "read-only SQL consumer" or
   "merge the plans" mode; the only advice is a separate alias, which means a
   second database, not the same one. See issue **#133**.
2. **A binary upload is base64 in JSON.** `bytes(max: 2mb)` bounds the
   **encoded** text, so the real photograph ceiling is 1.5 MiB and the payload
   is 33 % larger in memory and on the wire. See issue **#134**.
3. **A Go helper-only body file must not carry a `package` clause.** After
   #129 the file is spliced and `check` does catch the violation (A138), but
   the message calls a valid Go file "not valid Go: expected declaration,
   found 'package'". The example keeps helpers in their own file without the
   clause. Noted in the #129 recheck comment, not a separate issue.
4. **Nothing else blocked the example.** `io.find` with `order: 'field desc'`
   (a string, not an object) is the documented shape and its 400 names the
   field; `io.count` and `io.find` agree on `where`; a public op takes query
   parameters from the request without extra wiring.

### README «Чего не хватило» → issue

| Item | Issue |
|---|---|
| A141: a second SQL service with a different plan fails `check` and blocks `build`; a previously working module (082) breaks, no read-only/merge mode | #133 (new) |
| `bytes` request parameters are base64 text: `max` counts the encoded length, so a 2 MiB binary is refused and every upload costs +33 % | #134 (new) |
| Go helper-only body file must omit `package`; A138 says a valid Go file is "not valid Go" | #129 (comment, recheck) |

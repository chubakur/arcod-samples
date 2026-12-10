# 086 — Blinded clinical trial desk

A sponsor opens a randomized, double-blind trial with two arms and two sites.
**Node** is the door and the only SQL/OLAP writer; it seals one allocation
schedule per site into S3 at protocol creation. A site enrolls a subject and
**Go** draws the next slot from that schedule with one atomic counter, so the
arm is fixed before anyone can see it; the site receives only a kit number.
Only the `dsmb` realm role can unblind a subject. Sites report ePRO diaries and
adverse events; **Python** checks the diary window and turns the unblinded
snapshot into the DSMB CSV.

The point is a system, not a service plus a cache: six external systems, three
runtimes, six queue jobs, a role-gated unblinding door, a cross-language atomic
counter, and a read model in ClickHouse.

## Components

| Component | Runtime | Role | Provider(s) |
|---|---|---|---|
| `Api` | Node | HTTP door; trials, subjects, diaries, AEs, DSMB rows; the only SQL and OLAP writer; mail; three jobs | `postgres` (sql), `redis` (queue), `s3` (blob), `keycloak` (identity), `mailpit` (mail), `clickhouse` (olap), `local` (ids) |
| `Randomizer` | Go | consumer on `randomize_requested`: reads the sealed schedule, takes one atomic counter slot, answers with the arm and kit | `redis` (queue + kv), `s3` (blob) |
| `Statistician` | Python | consumer on `diary_received`: validates the day 1..14 window; consumer on `dsmb_requested`: builds the DSMB CSV from the snapshot | `redis` (queue), `s3` (blob) |

External systems in `.arcod/build/docker-compose.yml`: **PostgreSQL**, **Redis**
(queue and kv), **MinIO/S3**, **Keycloak**, **Mailpit**, **ClickHouse**. Six,
plus the three service containers.

## Flow

```
sponsor ──POST /v1/trials──> Api
                              │ schedule per site: balanced block, twice
                              │ S3/schedules/<trial>/<site>.json  (sealed)
                              └── Trial(open) ──> Postgres

site ──POST /v1/trials/:id/subjects──> Api ── Subject(screening)
                                             │ no arm, no kit in the row yet
                                             └── randomize_requested ──> Redis

                                  Randomizer (Go) <── scheduleKey
                                     │ BlobGetBytes(schedule)
                                     │ KV.Incr("alloc:<trial>:<site>") -> slot
                                     │ arm = schedule[(slot-1) % len]
                                     └── randomized {arm, kit} ──> Api.applyRandomized
                                                                   │ Subject(enrolled)
                                                                   │ EnrollmentEvent -> ClickHouse
                                                                   └── mail: kit only, arm sealed

dsmb ──GET /v1/subjects/:id/unblind──> Api   (roles: dsmb; site token = 403)

site ──POST /v1/subjects/:id/diary──> Api ── Diary(pending)
                                             └── diary_received ──> Statistician.checkDiary
                                                                     │ day 1..14 -> accepted
                                                                     └── diary_checked ──> Api.applyDiary
                                                                                           │ DiaryEvent -> ClickHouse

site ──POST /v1/subjects/:id/ae──> Api ── Ae(grade, serious = grade >= 3)
                                          │ AeEvent -> ClickHouse
                                          └── grade >= 3: one letter each to sponsor and DSMB

sponsor ──POST /v1/trials/:id/dsmb──> Api ── DsmbReport(building)
                                             │ unblinded snapshot -> S3/dsmb/<id>.json
                                             └── dsmb_requested ──> Statistician.buildDsmb
                                                                     │ CSV via csv.writer(StringIO)
                                                                     └── dsmb_ready ──> Api.applyDsmb
                                                                                          │ CSV -> S3
                                                                                          │ counters, status ready
                                                                                          └── mail to the DSMB desk
```

The draw has no read-then-write: the counter is one `INCR` at the raw Redis key,
so two subjects racing at the same site cannot share a slot. The schedule is
sealed in S3 before the first subject exists and no route returns it.

## API

| Method | Route | Role | What it does |
|---|---|---|---|
| GET | `/v1/ping` | — | liveness |
| POST | `/v1/trials` | sponsor | opens a protocol, seals the per-site schedules, returns the trial |
| POST | `/v1/trials/:trialId/subjects` | site | enrolls a screening subject, queues the draw |
| GET | `/v1/subjects/:subjectId` | any | blinded view: kit but no arm |
| GET | `/v1/subjects/:subjectId/unblind` | dsmb | the arm and the kit; a site token is 403 |
| GET | `/v1/trials/:trialId/subjects` | sponsor | blinded subject list with kits |
| POST | `/v1/subjects/:subjectId/diary` | site | ePRO entry; Python decides the window |
| POST | `/v1/subjects/:subjectId/ae` | site | adverse event; grade 3+ is serious and mails |
| POST | `/v1/trials/:trialId/dsmb` | sponsor | freezes the snapshot, queues the DSMB pack |
| GET | `/v1/dsmb/:reportId` | dsmb | counters and the CSV key |
| GET | `/v1/trials/:trialId/analytics` | sponsor | enrollment by arm, diaries, AEs from ClickHouse |
| GET | `/v1/trials/:trialId/stats` | sponsor | SQL counters |

## Run

```sh
arcod check
arcod build --impl --port 8092
arcod run --impl --port 8092      # Api :8092, Randomizer :8093, Statistician :8094
./smoke.sh                        # builds, runs, checks, tears down, prints PASS
arcod run --down --impl
```

`smoke.sh` honours `ARCOD_JS` to build with a specific compiler checkout
(`ARCOD_JS=/path/to/arcod/bin/arcod.mjs ./smoke.sh`).

Keycloak users (password = login): `spon` (sponsor), `site` (site), `dsmb`
(dsmb).

## What the smoke proves

One trial, four subjects (three at S1, one at S2, block 4), kits `KIT-001` …
`KIT-004`. The block order P,D,D,P is visible only through the DSMB door:
subject 1 = placebo, subject 2 = drug, subject 4 = placebo. The blinded view has
no `arm` field at all; a site token gets 403 on `/unblind`. A duplicate subject
code at the same trial is 409. Python accepts a day-1 diary and flags day 99 as
`out_of_window`. A grade-2 AE is recorded; a grade-4 AE is serious and mails the
sponsor and the DSMB desk. ClickHouse answers enrolled 4, armA 2, armB 2,
diaries 2, AEs 2, serious 1. Python builds the DSMB CSV from the unblinded
snapshot; the report row is `ready` with `dsmb/<id>.csv` and the DSMB mail
arrives. A site token gets 403 on the sponsor stats.

`check` is clean (0 errors); `build --impl` compiles the Go body inside the
image; the smoke ends with `PASS`.

## Experience with Arc

- **A blinded DTO is just another type.** `SubjectView` without `arm` is the
  contract, not a serializer flag: there is no route that could leak the field.
- **`roles:` on an operation** is the whole unblinding policy. The service lists
  `sponsor, site, dsmb` once, and `unblind` names `dsmb`; Keycloak realm roles
  carry through `io.actor()`, and a site token is 403 without body code.
- **The cross-language counter works.** Go's `KV.Incr` is the same raw Redis key
  Node would move; no lock table, no read-then-write. The draw is one line.
- **S3 is a good seal.** The schedule is written once by Node and read only by
  Go; `blobGetBytes` returns the exact bytes, and no HTTP route exposes the key.
- **Python's `csv` + `from io import StringIO`** finally build a real CSV without
  a hand-rolled sink (#128); quoting commas comes from the stdlib.
- Reserved SQL words in DTO fields (`arm`, `day`, `score`) needed no quoting.
- `io.find` answers a page object; a body that wants a list reads `.items` —
  worth remembering, but consistent across stores.

## README «Чего не хватило» → issue

| Item | Issue |
|---|---|
| OLAP: a `bool` in `where` is sent as JSON `true`; ClickHouse refuses `UInt8` parameter `p2`, the read answers 503 (`Code: 457`); the example filters by `grade >= 3` instead | #137 (new) |
| Python: a one-parameter job receives `{param: value}` while Node receives the bare value; a body ported between runtimes breaks at runtime and `check` is silent | #138 (new) |
| Mail: `to` is one address, no `cc`/`bcc`, a comma-separated list is 400; a sponsor+DSMB safety notice is two separate letters | #139 (new) |

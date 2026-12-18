# 058 — Localization hub: import in Go, quality gate in Python, bundles in Node

A localization system for a product catalogue. The owner imports a CSV of
source strings; a **Go** consumer splits it and counts words; a **Node** consumer
writes the catalogue rows; translators submit target text and a **Python**
service scores every submission against placeholders and the project glossary;
the owner approves the good rows and publishes a numbered JSON bundle, which a
second Node consumer writes to S3 and announces by mail.

## Components

```
owner ──POST /projects/:id/imports──▶ Api (node) ──sql──▶ Postgres
                                          │  └─ S3 imports/<id>.csv
                                          │ queue "imports" {csv}
                                          ▼
                                     Segmenter (go) ──kv import:<id>
                                          │ queue "segmented" {payload}
                                          ▼
                                     ingest (node) ──sql──▶ Translation rows
                                          │
translator ──POST .../translation──▶ Api ──HTTP──▶ Quality (python)
                                          │            score + issues
                                          ▼
owner ──POST .../approve──▶ Api ──sql──▶ approved rows
owner ──POST .../publish──▶ Api ──queue "bundles"
                                          ▼
                                     buildBundle (node)
                                          ├─ S3 bundles/<project>/vN.json
                                          └─ mail ──▶ Mailpit
client ──GET /projects/:id/bundles/:v──▶ Api ──S3 bytes──▶ application/json
```

| Component | Provider / runtime |
|---|---|
| `Api` edge, `ingest` and `buildBundle` consumers | `language: node` (default emitter) |
| `Segmenter` (`segment` job, `ping`) | `language: go` (port-kit, queue consumer) |
| `Quality` (`analyze`) | `language: python` (stdlib slice) |
| projects, members, imports, translations, bundles | `sql` → Postgres 16 |
| topics `imports`, `segmented`, `bundles`; Go import markers | `queue` / `kv` → Redis 7 |
| raw import CSV and published JSON bundles | `blob` → MinIO (moto) |
| sign-in and the project owner identity | `identity` → Keycloak 26 |
| publish letters | `mail` → Mailpit |

Five external systems (Keycloak, Postgres, Redis, S3, Mailpit), three runtimes
and three consumers in one module.

## API

| Method | Route | Who | What |
|---|---|---|---|
| POST | `/v1/projects` | Api | open a project; any authenticated user becomes its owner |
| GET | `/v1/projects` | Api | owned projects plus projects joined as a translator |
| POST | `/v1/projects/:id/join` | Api | join as translator; 201 first, 200 on replay |
| POST | `/v1/projects/:id/imports` | Api | owner-only CSV import; archived in S3, queued to Go |
| GET | `/v1/projects/:id/imports` | Api | import history with rows and words from Go |
| GET | `/v1/projects/:id/messages` | Api | catalogue for the owner and joined translators |
| POST | `/v1/projects/:id/messages/:key/translation` | Api | submit target text; Python scores it |
| POST | `/v1/projects/:id/messages/:key/approve` | Api | owner-only; only an `auto_ok` row passes |
| POST | `/v1/projects/:id/messages/:key/reject` | Api | owner-only; appends the reason to the issues |
| POST | `/v1/projects/:id/publish` | Api | owner-only; queues the next bundle version |
| GET | `/v1/projects/:id/bundles/:version` | Api | public JSON bytes from S3 |
| GET | `/v1/projects/:id/stats` | Api | totals, word volume, bundle count |
| GET | `/v1/dead` | Api | dead letters of the three topics |
| GET | `/v1/segmenter/ping` | Segmenter (go) | liveness of the Go consumer |
| POST | `/v1/analyze` | Quality (python) | placeholders + glossary score |

Topics: `imports` (Api → Segmenter), `segmented` (Segmenter → ingest),
`bundles` (Api → buildBundle).

## What the scenario proves

1. **A cross-runtime import.** The edge archives the CSV in S3, Go splits the
   text, deduplicates keys, counts 8 words and publishes a JSON payload; Node
   inserts the rows. `arcod check`, `build --impl` and `smoke.sh` all pass.
2. **Idempotent import replay.** A second import of the same keys inserts no
   duplicate rows: `(projectId, msgKey)` is unique and the consumer checks
   before inserting. The word total stays 8.
3. **Quality is a service, not an edge rule.** Python scores 100 for a good
   translation, 70 for a missing glossary term, 60 for a lost `{id}`
   placeholder. The Node edge only compares the score with the threshold.
4. **Review separation.** A translator can join, submit and read, but approve,
   reject and publish are owner-only (403 for the translator). A non-member
   cannot even read the catalogue.
5. **Human gate.** A `needs_review` row cannot be approved (409); it must be
   resubmitted after the issue is fixed. Reject appends the reason to the
   quality issues and the corrected row can pass.
6. **Versioned publishing.** Each publish creates the next version, the
   consumer writes `bundles/<project>/vN.json` to S3 and mails the owner.
   Version 2 has the same approved strings as version 1.
7. **Real downloads.** `GET .../bundles/1` returns the exact bytes with
   `content-type: application/json` and `content-disposition: ...
   filename="bundle.json"`.
8. **Counters in the database.** Stats use `count` and `aggregate` (word sum),
   not a full scan; an unknown project or bundle version is 404.

## Run

```bash
cd 058-localization-hub
arcod check                 # 0 errors; W050 on Go bodies is the known warning
arcod build --impl --port 8096
arcod run --impl --port 8096
./smoke.sh                  # builds, starts, drives the chain, prints PASS
arcod run --down --impl     # or: docker compose -f .arcod/build/docker-compose.yml down -v
```

The Node edge is on 8096, the Go segmenter on 8097, the Python quality service
on 8098. `smoke.sh` tears the stack down afterwards.

## Experience with Arc

What worked well:

- **A Go job consumer still feels native.** `job segment(...) { on: events.imports }`
  in a `language: go` service produced the consumer loop, retry and dead-letter
  handling; `io.QueuePublish` and `io.KV.Has/Set` were enough for the splitter.
  No handwritten client or glue.
- **Python as a scoring service.** `service Quality { language: python }` plus
  `external service QualityApi` and `bind ... -> endpoint(url:
  "http://service-quality:3000")` gave the Node edge a typed `analyze` call;
  `{score, issues, suggestion}` came back as declared.
- **List fields survive the contract.** `glossary: list<string>` on a project
  and `issues: list<string>` on a translation are stored and returned as real
  JSON arrays, including through `io.remote`.
- **Composite uniqueness plus a read guard.** `unique Translation.(projectId,
  msgKey)` and a find-before-insert made an import replay a no-op.
- **Two 2xx outcomes.** `status: created 201, existed 200` on `joinProject`
  answered 201 then 200 with the same membership.
- **Bytes and mail.** `blobPutBytes` wrote the bundle, `files.getBytes` +
  `file: "application/json"` served a real download, `mailSend` reached
  Mailpit.
- **Counters.** `io.count` and `io.aggregate(..., {op: "sum"})` produced the
  stats without reading every row.

What was missing or needed a workaround:

- **Go jobs could not read S3 or entity SQL.** At the time the Go kit carried
  only `kv` and `queue`, so the splitter received the whole CSV as a queue
  message instead of reading the archived object. Filed as
  [#76](https://github.com/chubakur/arcod/issues/76); the kit now has blob and
  the postgres kv facade, while entity-SQL is still absent (#117).
- **W050 is a false positive for nested Go bodies.** `arcod check` prints
  `W050 operation ping/segment has no body in impl/` although
  `impl/Segmenter/ping.go` and `segment.go` exist; `build` and `run` see them.
  This is the known mixed-language warning
  [#69](https://github.com/chubakur/arcod/issues/69).
- **Python cannot own a job.** The Python kit refuses `job`, so the quality
  gate is an HTTP service and Node owns the consumer. Known
  [#71](https://github.com/chubakur/arcod/issues/71).
- **A Go service without SQL still gets the full SQL changelog.** `build`
  writes `migrations-service-segmenter/0001..0006`. No container runs them, but
  the tree is misleading; known
  [#75](https://github.com/chubakur/arcod/issues/75).
- **No shared impl module.** The membership check is repeated in five bodies
  under different helper names because every `impl/*` file is concatenated into
  one module; the same constraint is tracked as
  [#39](https://github.com/chubakur/arcod/issues/39).
- `arcod check` reports 17 warnings: W012 for every operation without examples
  and the two W050 above; there are no errors.

## Обновление 18.12.2026

Закрыты и проверены: #69/#71/#75/#76 — Go-джобы читают S3/blob, Python-сервис
может владеть job-консьюмером, пустой SQL-чейнджлог не генерируется, а общие
хелперы живут в `impl/lib/*.mjs`.

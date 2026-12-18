# 059 — Course platform: video in Node, counters in Go, grading in Python

An online course system. An instructor opens a course, uploads a lesson video
and writes a quiz. A **Node** consumer probes the video through an external
transcoder vendor, writes a rendition manifest to S3 and flips the lesson to
ready. A **Go** consumer turns each lesson-completion event into a per-student
counter in Redis. A **Python** service grades quiz answers against the hidden
key. When the Go counter says every ready lesson is complete and at least one
attempt passed, a second Node consumer writes the certificate JSON to S3 and
mails it to the student.

## Components

```
instructor ──POST /courses, /lessons, /quiz──▶ Api (node) ──sql──▶ Postgres
                                                   │  └─ S3 videos/<course>/<lesson>.mp4
                                                   │ queue "videos" {lessonId}
                                                   ▼
                                             transcodeLesson (node)
                                                   ├─ S3 bytes
                                                   ├─ HTTP ──▶ Transcoder mock
                                                   ├─ S3 renditions/<course>/<lesson>.json
                                                   └─ mail ──▶ instructor

student ──POST .../complete──▶ Api ──sql──▶ LessonProgress
                                 │ queue "progress" {courseId,studentId,lessonId}
                                 ▼
                            track (go) ──kv──▶ count:<course>:<student>
                                 ▲
student ──POST .../certificate──▶ Api ──HTTP GET progress──┘
                                 │
                                 ├─ HTTP ──▶ Grader (python) for quiz attempts
                                 │ queue "certificates" {certificateId}
                                 ▼
                            issueCertificate (node)
                                 ├─ S3 certificates/<course>/<id>.json
                                 └─ mail ──▶ student
student ──GET /certificates/:id/file──▶ Api ──S3 bytes──▶ application/json
```

| Component | Provider / runtime |
|---|---|
| `Api` edge, `transcodeLesson` and `issueCertificate` consumers | `language: node` (default emitter) |
| `Progress` (`track` job, `progressStats`, `ping`) | `language: go` (kv + queue consumer) |
| `Grader` (`grade`) | `language: python` (stdlib) |
| courses, lessons, enrolments, progress, quizzes, attempts, certificates | `sql` → Postgres 16 |
| topics `videos`, `progress`, `certificates`; completion counters | `queue` / `kv` → Redis 7 |
| uploaded videos, rendition manifests, certificate JSON | `blob` → MinIO (moto) |
| sign-in and the instructor/student identity | `identity` → Keycloak 26 |
| welcome, lesson-ready and certificate letters | `mail` → Mailpit |
| video probe and rendition metadata | external `TranscoderApi` → host mock on 8094 |

Six external systems (Keycloak, Postgres, Redis, S3, Mailpit, transcoder
vendor), three runtimes and three consumers in one module.

## API

| Method | Route | Who | What |
|---|---|---|---|
| POST | `/v1/courses` | Api | open a draft course; any authenticated user becomes its instructor |
| POST | `/v1/courses/:id/publish` | Api | owner-only; requires at least one `ready` lesson |
| POST | `/v1/courses/:id/lessons` | Api | owner-only; uploads video bytes to S3 and queues the probe |
| POST | `/v1/courses/:id/lessons/:lessonId/quiz` | Api | owner-only; stores the hidden answer key and pass score |
| GET | `/v1/courses` | Api | public catalogue of published courses |
| GET | `/v1/courses/:id/lessons` | Api | public lesson metadata (never the key or the video) |
| POST | `/v1/courses/:id/enrollments` | Api | join; 201 first, 200 on replay, welcome letter on the first |
| GET | `/v1/enrollments` | Api | the caller's enrolments |
| POST | `/v1/courses/:id/lessons/:lessonId/complete` | Api | mark a ready lesson complete; 201 first, 200 on replay; queues a progress event |
| POST | `/v1/courses/:id/lessons/:lessonId/quiz/attempt` | Api | submit answers; Python grades them |
| POST | `/v1/courses/:id/certificate` | Api | cross-runtime gate; 201 first, 200 on replay, 409 until complete |
| GET | `/v1/certificates/:id/file` | Api | issued certificate as JSON bytes; student or instructor |
| GET | `/v1/courses/:id/stats` | Api | instructor dashboard counts |
| GET | `/v1/dead` | Api | dead letters across the three topics |
| GET | `/v1/progress/ping` | Progress (go) | liveness of the Go consumer |
| GET | `/v1/progress/:courseId/:studentId` | Progress (go) | live completion counter and last lesson |
| POST | `/v1/grade` | Grader (python) | compare a submitted list with the hidden key |

Topics: `videos` (Api → Node consumer), `progress` (Api → Go consumer),
`certificates` (Api → Node consumer).

## What the scenario proves

1. **A cross-runtime video pipeline.** The edge writes the upload to S3 and
   queues only the lesson id; the Node consumer reads the bytes, calls the
   external vendor, writes `renditions/<course>/<lesson>.json` to S3 and flips
   the row to `ready` with the returned duration. `arcod check`,
   `build --impl` and `smoke.sh` pass; the smoke's 3.6 KB upload becomes a
   7-second rendition.
2. **Idempotent enrolment.** A second `POST .../enrollments` answers 200 with
   the same row and does not send a second welcome letter; the unique
   `(courseId, studentId)` pair is the guard.
3. **A Go consumer that owns state.** `track` deduplicates with
   `done:<course>:<student>:<lesson>` and keeps one counter per student in
   Redis. A replay of the HTTP completion answers 200 and publishes nothing,
   so the Go counter stays at 1.
4. **Python as the grading service.** The edge never compares answers: it sends
   the submitted list and the hidden key to `POST /v1/grade`. Two of three
   correct answers is 67 and `passed: false`; three of three is 100 and
   `passed: true`. Case and surrounding spaces are ignored by the Python body.
5. **A genuine cross-runtime gate.** `requestCertificate` compares the SQL
   lesson count with the Go service's Redis counter. A student who completed
   the lesson but failed the quiz gets 409; one who has not completed anything
   also gets 409.
6. **Asynchronous issuing.** The request inserts a `queued` certificate and
   returns; the consumer writes the JSON to S3, flips the row to `issued` and
   mails the student. A replay of the request returns the same row with 200.
7. **Real downloads and access control.** `GET .../file` returns the exact
   bytes with `application/json` and `content-disposition: ... filename=
   "certificate.json"`; the student and the instructor can read it, another
   student gets 403.
8. **Counters, not scans.** Dashboard stats use `count`; the smoke requires
   1 lesson, 2 enrolments, 1 completion and 1 issued certificate, then requires
   an empty dead-letter list.

## Run

```bash
cd 059-course-platform
arcod check                 # 0 errors; W050 on Go bodies is the known warning
arcod build --impl --port 8091
./smoke.sh                  # builds, starts, drives the chain, prints PASS
arcod run --down --impl     # or: docker compose -f .arcod/build/docker-compose.yml down -v
```

`smoke.sh` starts the transcoder mock on host port 8094, then the Node edge on
8091, the Go progress service on 8092 and the Python grader on 8093. It tears
the stack down (and kills the mock) on exit.

## Experience with Arc

What worked well:

- **A Go consumer with only kv is enough for live counters.** `job track(...) { on: events.progress }`
  in a `language: go` service produced the consumer loop, retry and
  dead-letter handling; `io.KV.Has/Get/Set` covered deduplication and counting.
  The edge read the same keys through a normal external service contract.
- **Python as a scoring service is a clean seam.** `service Grader { language: python }`
  plus `external service GraderApi` gave the edge a typed call and kept the
  answer key out of the response.
- **External calls from a job work.** `io.remote('TranscoderApi', ...)` inside
  `transcodeLesson` reached a host mock through the generated
  `host.docker.internal` rewrite; manifest bytes, the mail and the status flip
  all ran in one delivery.
- **File responses carry real bytes.** `certificateFile` with `file:
  "application/json", "certificate.json"` returned the S3 object with the
  right type and name, and `bytes` survived the round trip.
- **Composite uniqueness and `status: created 201, existed 200`** made the four
  replay cases (enrol, complete, certificate, quiz guard) one-liners.

What was missing (filed as issues):

- **#71** — a Python service cannot own a job, so the grader is HTTP-only; a
  Python consumer that grades queued attempts is impossible today.
- **#76** — a Go job cannot read blob or SQL. The video consumer therefore
  lives in Node: a Go consumer would need the S3 bytes and the lesson row.
- **#75** — the Go service gets the whole SQL changelog in
  `migrations-service-progress`, even though it uses only kv.
- **#69** — `W050` still fires on every Go body in a mixed-language module
  (warning only; check has 0 errors).
- **#70** — `A097` counts a literal `status: 'ready'` inside a `where`
  filter as an HTTP outcome; the workaround is a variable.
- **#77** — `A003` scans comments inside a service block: a comment mentioning
  "Redis" is treated as a provider leaked into the model.
- **#78** — two services cannot share an operation name. `Api.stats` and
  `Progress.stats` made `check` attribute the Node body to the Go service
  (A027/A105); the Go op was renamed `progressStats`.

Known limits of the example: the "video" is a text payload in JSON (no multipart
upload yet), the transcoder mock only derives a duration and checksum from the
byte count, and the platform has no payments or per-lesson access control.

## Обновление 18.12.2026

Закрыты и проверены: #69/#70/#71/#75/#76/#77/#78 — смешанный модуль проходит
`check` без ложных W050/A097/A003, Python владеет джобом, Go-джоб читает blob,
одноимённые операции в разных сервисах больше не путаются.

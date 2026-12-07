module schedule_forge @0.1.0 {
  meta {
    owner: "@genry"
    status: draft
    since: "2026-12-07"
  }
}

use capability arcod.std.sql @1
use capability arcod.std.kv @1
use capability arcod.std.queue @1
use capability arcod.std.blob @1
use capability arcod.std.mail @1
use capability arcod.std.identity @1
use capability arcod.std.ids @1

// Schedule Forge: a cron control plane for recurring delivery jobs.
//
// A schedule owns a dataset in S3. A Node tick loop (a self-rescheduling queue
// message, because Arcod has no cron runner) claims every due schedule, starts
// a run and advances nextAt. The Go planner splits the dataset into batches and
// publishes one batch per message; the Node edge delivers each batch to an
// external gateway, retrying a failed batch with a delayed message. The Go
// collector counts terminal batches and closes the run; Node writes the run,
// alerts on failures and publishes a summary; Python computes the delivery
// report from that summary.
//
// External systems: PostgreSQL, Redis (queue + kv), MinIO/S3, Keycloak,
// Mailpit and the delivery gateway mock. Three languages, seven background
// jobs (four Node, two Go, one Python).

type Schedule = {
  id: string,
  ownerId: string,
  ownerEmail: email,
  name: string,
  rule: string,
  channel: string,
  datasetKey: string,
  datasetBytes: int,
  lines: int,
  batchSize: int,
  maxAttempts: int,
  paused: bool,
  phase: string,
  nextAt: datetime,
  lastRunAt: string,
  runCount: int,
  failStreak: int,
  createdAt: datetime,
  updatedAt: datetime
}
type ScheduleAck = { id: string, name: string, rule: string, nextAt: datetime }
type ScheduleRun = {
  id: string,
  scheduleId: string,
  ownerId: string,
  phase: string,
  batchCount: int,
  okBatches: int,
  failedBatches: int,
  attempts: int,
  payloadBytes: int,
  qualityPct: int,
  reportKey: string,
  startedAt: datetime,
  finishedAt: string,
  error: string
}
type RunAck = { id: string, scheduleId: string, phase: string }
type DeliveryBatch = {
  id: string,
  runId: string,
  index: int,
  phase: string,
  attempts: int,
  httpStatus: int,
  bytes: int
}
type SchedulerStats = {
  schedules: int,
  active: int,
  runs: int,
  delivered: int,
  failed: int,
  batches: int,
  retriedBatches: int,
  qualityPct: int
}
type SinkAck = { accepted: bool, calls: int }

error Unauthorized
error Forbidden
error NotFound
error Invalid
error Conflict

// The customer's delivery gateway. It is idempotent per (run, batch, attempt)
// and counts calls, which is how the smoke proves a retry happened.
external service SinkApi : http {
  contract {
    op deliver(channel: string, runId: string, index: int, attempt: int, payload: string) -> SinkAck {
      route: "POST /v1/deliver"
    }
  }
}

service Api : http {
  uses store: sql
  uses cache: kv(ttl: 3600s)
  uses events: queue
  uses files: blob
  uses mail: mail
  uses auth: identity
  uses uuid: ids

  effects {
    allow store.insert, store.fetch, store.find, store.update, store.updateWhere,
          store.count, store.aggregate,
          cache.get, cache.set, cache.claim,
          events.publish, events.publishLater,
          files.get, files.getBytes, files.put,
          mail.send, auth.actor, uuid.new,
          SinkApi.deliver
    deny net, fs, exec
  }

  contract {
    public op ping() -> { ok: bool } {
      route: "GET /v1/ping"
      status: 200
      errors: none
      post: result.ok
    }

    auth op createSchedule(name: string, rule: string, channel: string, content: string, batchSize: int, maxAttempts: int) -> ScheduleAck {
      route: "POST /v1/schedules"
      status: 201
      effects: store.insert, files.put, events.publish, cache.claim, cache.set,
               mail.send, auth.actor, uuid.new
      errors: Unauthorized, Invalid
      post: result.id != null
      on error Unauthorized: name != null
      on error Invalid: name != null
    }

    auth op listSchedules() -> list<Schedule> {
      route: "GET /v1/schedules"
      status: 200
      effects: store.find, auth.actor
      errors: Unauthorized
      post: result != null
      on error Unauthorized: result != null
    }

    auth op getSchedule(scheduleId: string) -> Schedule {
      route: "GET /v1/schedules/:scheduleId"
      status: 200
      effects: store.fetch, auth.actor
      errors: Unauthorized, NotFound, Forbidden
      post: result.id != null
      on error Unauthorized: scheduleId != null
      on error NotFound: scheduleId != null
      on error Forbidden: scheduleId != null
    }

    auth op pauseSchedule(scheduleId: string) -> ScheduleAck {
      route: "POST /v1/schedules/:scheduleId/pause"
      status: 200
      effects: store.fetch, store.update, auth.actor
      errors: Unauthorized, NotFound, Forbidden
      post: result.id != null
      on error Unauthorized: scheduleId != null
      on error NotFound: scheduleId != null
      on error Forbidden: scheduleId != null
    }

    auth op resumeSchedule(scheduleId: string) -> ScheduleAck {
      route: "POST /v1/schedules/:scheduleId/resume"
      status: 200
      effects: store.fetch, store.update, auth.actor
      errors: Unauthorized, NotFound, Forbidden
      post: result.id != null
      on error Unauthorized: scheduleId != null
      on error NotFound: scheduleId != null
      on error Forbidden: scheduleId != null
    }

    // A manual run works even while the schedule is paused: pausing stops the
    // clock, not the operator.
    auth op triggerSchedule(scheduleId: string) -> RunAck {
      route: "POST /v1/schedules/:scheduleId/trigger"
      status: 202
      effects: store.fetch, store.insert, store.update, events.publish,
               auth.actor, uuid.new
      errors: Unauthorized, NotFound, Forbidden, Conflict
      post: result.id != null
      on error Unauthorized: scheduleId != null
      on error NotFound: scheduleId != null
      on error Forbidden: scheduleId != null
      on error Conflict: scheduleId != null
    }

    auth op listRuns(scheduleId: string) -> list<ScheduleRun> {
      route: "GET /v1/runs"
      status: 200
      effects: store.find, store.fetch, auth.actor
      errors: Unauthorized, NotFound, Forbidden
      post: result != null
      on error Unauthorized: scheduleId != null
      on error NotFound: scheduleId != null
      on error Forbidden: scheduleId != null
    }

    auth op getRun(runId: string) -> ScheduleRun {
      route: "GET /v1/runs/:runId"
      status: 200
      effects: store.fetch, auth.actor
      errors: Unauthorized, NotFound, Forbidden
      post: result.id != null
      on error Unauthorized: runId != null
      on error NotFound: runId != null
      on error Forbidden: runId != null
    }

    // The Python analyst's report is a real downloadable JSON, not a string
    // wrapped in a JSON envelope.
    auth op downloadReport(runId: string) -> bytes {
      route: "GET /v1/runs/:runId/report"
      file: "application/json", "report.json"
      effects: store.fetch, files.getBytes, auth.actor
      errors: Unauthorized, NotFound, Forbidden, Conflict
      post: result != null
      on error Unauthorized: runId != null
      on error NotFound: runId != null
      on error Forbidden: runId != null
      on error Conflict: runId != null
    }

    auth op stats() -> SchedulerStats {
      route: "GET /v1/stats"
      status: 200
      effects: store.count, store.aggregate, auth.actor
      errors: Unauthorized
      post: result.schedules >= 0
      on error Unauthorized: result != null
    }

    // The self-rescheduling clock. seq is the guard that a retried message
    // cannot start a second chain.
    job tick(seq: int) {
      on: events.tick
      retry: 2
      effects: store.find, store.insert, store.updateWhere, store.update,
               events.publish, events.publishLater, cache.claim, uuid.new
      errors: none
    }

    // Deliver one batch to the gateway. A failed attempt is not a dead job: it
    // re-publishes itself with a delay, and only the last attempt reports a
    // failure to the collector.
    job deliver(runId: string, index: int, key: string, channel: string, attempt: int, maxAttempts: int) {
      on: events.batch_requested
      retry: 1
      effects: store.insert, store.updateWhere, files.get,
               events.publish, events.publishLater,
               SinkApi.deliver
      errors: none
    }

    // Close the run from the collector's verdict, write the summary object and
    // ask Python for the report. A failed run alerts the owner; three failed
    // runs in a row pause the schedule.
    job completeRun(runId: string, ok: int, failed: int, attempts: int) {
      on: events.run_completed
      retry: 3
      effects: store.fetch, store.find, store.update, store.updateWhere,
               files.put, events.publish, mail.send
      errors: none
    }

    // Attach the Python report and mail it to the owner.
    job attachReport(runId: string, reportKey: string, qualityPct: int, retryOverhead: int) {
      on: events.report_ready
      retry: 3
      effects: store.fetch, store.update, mail.send
      errors: none
    }
  }
}

// The Go planner owns no SQL: it reads the dataset from S3, cuts it into
// batches, writes each batch object and counts the expected batches in Redis.
// The collector is the second job: it dedupes terminal batch messages with one
// SET NX and closes the run exactly once.
service Planner : http {
  language: go
  uses files: blob
  uses counters: kv
  uses events: queue

  effects {
    allow files.get, files.getBytes, files.put, files.putBytes,
          counters.claim, counters.counter, counters.get, counters.set,
          events.publish
  }

  contract {
    public op ping() -> { ok: bool } {
      route: "GET /v1/ping"
      status: 200
      errors: none
      post: result.ok
    }

    job plan(runId: string, scheduleId: string, datasetKey: string, batchSize: int, channel: string, maxAttempts: int, at: string) {
      on: events.run_requested
      retry: 3
      effects: files.getBytes, files.put, counters.set, events.publish
      errors: none
    }

    job collect(runId: string, index: int, ok: bool, attempt: int) {
      on: events.batch_done
      retry: 3
      effects: counters.claim, counters.counter, counters.get, events.publish
      errors: none
    }
  }
}

// The Python analyst reads the run summary written by Node, computes retry
// overhead and the batch-size distribution, and writes a JSON report.
service Analyst : http {
  language: python
  uses files: blob
  uses events: queue

  effects {
    allow files.get, files.put, events.publish
  }

  contract {
    public op ping() -> { ok: bool } {
      route: "GET /v1/ping"
      status: 200
      errors: none
      post: result.ok
    }

    job report(runId: string, summaryKey: string) {
      on: events.report_requested
      retry: 3
      effects: files.get, files.put, events.publish
      errors: none
    }
  }
}

environment dev {
  bind store -> postgres(host: "db", port: 5432)
  bind cache -> redis(host: "queue", port: 6379)
  bind counters -> redis(host: "queue", port: 6379)
  bind events -> redis(host: "queue", port: 6379)
  bind files -> s3(host: "s3", port: 9000)
  bind mail -> mailpit
  bind auth -> keycloak(host: "idp", import: "realm.json")
  bind uuid -> local
  bind SinkApi -> endpoint(url: "http://localhost:8094")
  deploy docker
}

module factory_oee @0.1.0 {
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
use capability arcod.std.olap @1
use capability arcod.std.mail @1
use capability arcod.std.identity @1
use capability arcod.std.ids @1

// Factory OEE: work orders, machine runs, downtime, counter batches and
// quality samples. The service is a system, not a CRUD table:
//
//   Api (Node)      the door and the only SQL writer: machines, work orders,
//                   runs, downtime, batch uploads and inspections. A batch
//                   is stored in S3 and announced by pointer; an inspection
//                   stores its samples in S3 and announces the pointer.
//   Edge (Go)       a consumer on batch_uploaded: reads the NDJSON counter
//                   batch from S3, detects resets and downtime transitions,
//                   and publishes the screened summary.
//   Quality (Python) a consumer on inspection_recorded: reads the samples
//                   from S3, computes mean, sigma, Cp and Cpk, writes the
//                   quality report back to S3 and publishes the verdict.
//
// Seven external systems: PostgreSQL, Redis (queue), MinIO/S3, ClickHouse,
// Keycloak, Mailpit and an ERP material mock over HTTP. Three languages,
// three background consumers.

type Machine = {
  id: string,
  code: string,
  name: string,
  line: string,
  idealCycleMs: int,
  phase: string,
  createdAt: datetime
}
type MachineAck = { id: string, code: string, phase: string }

type WorkOrder = {
  id: string,
  code: string,
  sku: string,
  targetQty: int,
  producedQty: int,
  scrapQty: int,
  materialReservation: string,
  phase: string,
  dueAt: datetime,
  createdAt: datetime,
  updatedAt: datetime
}
type WorkOrderAck = { id: string, code: string, materialReservation: string, phase: string }

type Run = {
  id: string,
  workOrderId: string,
  machineId: string,
  shift: string,
  phase: string,
  goodQty: int,
  scrapQty: int,
  plannedSeconds: int,
  downtimeSeconds: int,
  oeeLoaded: bool,
  startedAt: datetime,
  endedAt: datetime?,
  createdAt: datetime,
  updatedAt: datetime
}
type RunAck = { id: string, phase: string }

type Downtime = {
  id: string,
  runId: string,
  machineId: string,
  reason: string,
  minutes: int,
  createdAt: datetime
}

type Batch = {
  id: string,
  runId: string,
  machineId: string,
  blobKey: string,
  lines: int,
  goodQty: int,
  scrapQty: int,
  downtimeSeconds: int,
  anomalies: int,
  phase: string,
  createdAt: datetime,
  updatedAt: datetime
}
type BatchAck = { id: string, phase: string, blobKey: string }

type Inspection = {
  id: string,
  runId: string,
  sourceKey: string,
  sampleSize: int,
  mean: float,
  stdev: float,
  cp: float,
  cpk: float,
  verdict: string,
  reportKey: string,
  phase: string,
  createdAt: datetime,
  updatedAt: datetime
}
type InspectionAck = { id: string, phase: string, sampleSize: int }

type Oee = { period: string, runs: int, goodQty: int, scrapQty: int, avgOeeBps: int }
type JobAck = { accepted: bool, topic: string }

type OeeEvent = {
  runId: string,
  machineId: string,
  period: string,
  goodQty: int,
  scrapQty: int,
  plannedSeconds: int,
  downtimeSeconds: int,
  oeeBps: int,
  occurredAt: datetime
}

external service Erp : http {
  contract {
    op issueMaterial(input: { workOrderId: string, sku: string, qty: int }) -> { reservation: string, status: string } {
      route: "POST /material-issue"
    }
  }
}

error Unauthorized
error NotFound
error Invalid
error Conflict
error Unavailable

service Api : http {
  uses store: sql
  uses events: queue
  uses files: blob
  uses analytics: olap(orderBy: "occurredAt", ttl: 180d)
  uses mail: mail
  uses auth: identity
  uses uuid: ids

  effects {
    allow store.insert, store.fetch, store.find, store.update, store.updateWhere,
          events.publish,
          files.put,
          analytics.append, analytics.select,
          mail.send, auth.actor, uuid.new,
          Erp.issueMaterial
    deny net, fs, exec
  }

  contract {
    public op ping() -> { ok: bool } {
      route: "GET /v1/ping"
      status: 200
      errors: none
      post: result.ok
    }

    auth op createMachine(code: string, name: string, line: string, idealCycleMs: int) -> MachineAck {
      route: "POST /v1/machines"
      status: 201
      errors: Unauthorized, Invalid, Conflict
      post: result.id != null
      on error Unauthorized: code != null
      on error Invalid: code != null
      on error Conflict: code != null
    }

    // Material is reserved in the ERP, not in this database. A refusal is a
    // declared Unavailable, and the body catches the remote failure.
    auth op createWorkOrder(code: string, sku: string, targetQty: int, dueAt: datetime) -> WorkOrderAck {
      route: "POST /v1/work-orders"
      status: 201
      effects: store.insert, auth.actor, uuid.new, Erp.issueMaterial
      errors: Unauthorized, Invalid, Conflict, Unavailable
      post: result.id != null
      on error Unauthorized: code != null
      on error Invalid: targetQty != null
      on error Conflict: code != null
      on error Unavailable: sku != null
    }

    auth op startRun(workOrderId: string, machineId: string, shift: string, plannedSeconds: int) -> RunAck {
      route: "POST /v1/runs"
      status: 201
      effects: store.insert, store.fetch, store.update, auth.actor, uuid.new
      errors: Unauthorized, Invalid, NotFound
      post: result.id != null
      on error Unauthorized: workOrderId != null
      on error Invalid: plannedSeconds != null
      on error NotFound: machineId != null
    }

    auth op recordDowntime(runId: string, reason: string, minutes: int) -> { id: string, downtimeSeconds: int } {
      route: "POST /v1/runs/:runId/downtime"
      status: 201
      effects: store.insert, store.fetch, store.updateWhere, auth.actor, uuid.new
      errors: Unauthorized, Invalid, NotFound
      post: result.id != null
      on error Unauthorized: runId != null
      on error Invalid: minutes != null
      on error NotFound: runId != null
    }

    // The body of the batch is stored once in S3; the queue carries only the
    // pointer. Go reads the object, not a copy of it in the message.
    auth op uploadBatch(runId: string, payload: string) -> BatchAck {
      route: "POST /v1/runs/:runId/batches"
      status: 202
      effects: store.insert, store.fetch, files.put, events.publish, auth.actor, uuid.new
      errors: Unauthorized, Invalid, NotFound
      post: result.id != null
      on error Unauthorized: runId != null
      on error Invalid: payload != null
      on error NotFound: runId != null
    }

    auth op recordInspection(runId: string, measurements: list<float>, usl: float, lsl: float) -> InspectionAck {
      route: "POST /v1/runs/:runId/inspections"
      status: 202
      effects: store.insert, store.fetch, files.put, events.publish, auth.actor, uuid.new
      errors: Unauthorized, Invalid, NotFound
      post: result.id != null
      on error Unauthorized: runId != null
      on error Invalid: measurements != null
      on error NotFound: runId != null
    }

    auth op completeRun(runId: string, goodQty: int, scrapQty: int) -> RunAck {
      route: "POST /v1/runs/:runId/complete"
      status: 200
      effects: store.fetch, store.update, store.updateWhere, events.publish, auth.actor
      errors: Unauthorized, Invalid, NotFound
      post: result.id != null
      on error Unauthorized: runId != null
      on error Invalid: goodQty != null
      on error NotFound: runId != null
    }

    auth op run(runId: string) -> Run {
      route: "GET /v1/runs/:runId"
      status: 200
      effects: store.fetch, auth.actor
      errors: Unauthorized, NotFound
      post: result.id != null
      on error Unauthorized: runId != null
      on error NotFound: runId != null
    }

    auth op inspection(inspectionId: string) -> Inspection {
      route: "GET /v1/inspections/:inspectionId"
      status: 200
      effects: store.fetch, auth.actor
      errors: Unauthorized, NotFound
      post: result.id != null
      on error Unauthorized: inspectionId != null
      on error NotFound: inspectionId != null
    }

    auth op oee(period: string) -> Oee {
      route: "GET /v1/oee"
      status: 200
      effects: analytics.select, auth.actor
      errors: Unauthorized, Invalid
      post: result.period != null
      on error Unauthorized: period != null
      on error Invalid: period != null
    }

    auth op rebuildOee(period: string) -> JobAck {
      route: "POST /v1/oee/rebuild"
      status: 202
      effects: events.publish, auth.actor
      errors: Unauthorized, Invalid
      post: result.topic != null
      on error Unauthorized: period != null
      on error Invalid: period != null
    }

    job finalizeBatch(batchId: string, runId: string, machineId: string, lines: int, goodQty: int, scrapQty: int, downtimeSeconds: int, anomalies: int, at: string) {
      on: events.batch_screened
      retry: 3
      effects: store.fetch, store.update, store.updateWhere, mail.send
      errors: none
    }

    job closeInspection(inspectionId: string, runId: string, mean: float, stdev: float, cp: float, cpk: float, verdict: string, reportKey: string, at: string) {
      on: events.inspection_scored
      retry: 3
      effects: store.fetch, store.update, mail.send
      errors: none
    }

    job loadOee(period: string, at: string) {
      on: events.oee_requested
      retry: 3
      effects: store.find, store.fetch, store.update, analytics.append
      errors: none
    }
  }
}

service Edge : http {
  language: go
  uses files: blob
  uses events: queue

  effects {
    allow files.get, events.publish
  }

  contract {
    public op ping() -> { ok: bool } {
      route: "GET /v1/ping"
      status: 200
      errors: none
      post: result.ok
    }

    job screen(batchId: string, runId: string, machineId: string, blobKey: string, at: string) {
      on: events.batch_uploaded
      retry: 3
      effects: files.get, events.publish
      errors: none
    }
  }
}

service Quality : http {
  language: python
  uses files: blob
  uses events: queue
  uses cache: kv

  effects {
    allow files.get, files.put, events.publish, cache.counter
  }

  contract {
    public op ping() -> { ok: bool } {
      route: "GET /v1/ping"
      status: 200
      errors: none
      post: result.ok
    }

    public op stats() -> { scored: int } {
      route: "GET /v1/stats"
      status: 200
      effects: cache.counter
      errors: none
      post: result.scored != null
    }

    job score(inspectionId: string, runId: string, sourceKey: string, sampleSize: int, at: string) {
      on: events.inspection_recorded
      retry: 3
      effects: files.get, files.put, events.publish, cache.counter
      errors: none
    }
  }
}

environment dev {
  bind store -> postgres(host: "db", port: 5432)
  bind cache -> redis(host: "queue", port: 6379)
  bind events -> redis(host: "queue", port: 6379)
  bind files -> s3(host: "s3", port: 9000)
  bind analytics -> clickhouse(host: "olap", port: 8123)
  bind auth -> keycloak(host: "idp", import: "realm.json")
  bind mail -> mailpit
  bind uuid -> local
  bind Erp -> endpoint(url: "http://host.docker.internal:9098")
  deploy docker
}

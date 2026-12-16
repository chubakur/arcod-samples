module coldchain_guard @0.1.0 {
  meta {
    owner: "@genry"
    status: draft
    since: "2026-12-16"
  }
}

use capability arcod.std.sql @1
use capability arcod.std.kv @1
use capability arcod.std.queue @1
use capability arcod.std.blob @1
use capability arcod.std.mail @1
use capability arcod.std.identity @1
use capability arcod.std.olap @1
use capability arcod.std.ids @1

// Cold-chain guard for pharmaceutical shipments. A logistics site registers a
// shipment with a temperature window and unit count. Sensor batches arrive as
// NDJSON in S3; the Go Ingest consumer reads every batch, compares readings
// with the shipment snapshot from S3 and writes a checked summary. The Python
// Assessor turns the summary into lost units, severity, a CSV file and a
// ClickHouse ColdMetric row (Python OLAP), then emits assessment_ready. Node
// Api is the door and the only SQL writer: it stores sites, shipments, batches,
// excursions and dispositions, fences each batch once, updates the shipment
// state, mails the site and lets a quality manager release or destroy a lot.
//
//   Api (Node)       HTTP door, SQL state, S3 snapshots/readings/CSV, mail.
//   Ingest (Go)      consumer on reading_batch: S3 NDJSON -> checked summary.
//   Assessor (Py)    consumer on batch_checked: severity, lost units, CSV,
//                    ClickHouse metric, publishes assessment_ready.
//   Api job          consumer on assessment_ready: Excursion row, shipment
//                    state, alert mail.
//
// External systems: PostgreSQL, Redis (cache + queue), MinIO/S3, Keycloak,
// Mailpit, ClickHouse. Six. Three languages, three consumers.

error Unauthorized status 401
error Forbidden status 403
error NotFound status 404
error Invalid status 400
error Conflict status 409

type Site = {
  id: string,
  name: string,
  email: email,
  createdAt: datetime,
  updatedAt: datetime
}

type Shipment = {
  id: string,
  siteId: string,
  siteEmail: email,
  lotCode: string,
  product: string,
  minTempX10: int,
  maxTempX10: int,
  units: int,
  state: string,
  severity: string,
  lostUnits: int,
  batches: int,
  createdAt: datetime,
  updatedAt: datetime
}

type Batch = {
  id: string,
  shipmentId: string,
  sensorId: string,
  readings: int,
  minTempX10: int,
  maxTempX10: int,
  excursionMinutes: int,
  limitMinX10: int,
  limitMaxX10: int,
  units: int,
  state: string,
  lostUnits: int,
  severity: string,
  summaryKey: string,
  csvKey: string,
  createdAt: datetime,
  updatedAt: datetime
}

type Excursion = {
  id: string,
  batchId: string,
  shipmentId: string,
  lotCode: string,
  minTempX10: int,
  maxTempX10: int,
  limitMinX10: int,
  limitMaxX10: int,
  excursionMinutes: int,
  lostUnits: int,
  severity: string,
  reason: string,
  createdAt: datetime
}

type Disposition = {
  id: string,
  shipmentId: string,
  decision: string,
  note: string,
  decidedBy: string,
  createdAt: datetime
}

type ColdMetric = {
  id: string,
  batchId: string,
  shipmentId: string,
  lotCode: string,
  sensorId: string,
  readings: int,
  minTempX10: int,
  maxTempX10: int,
  excursionMinutes: int,
  lostUnits: int,
  severity: string,
  recordedAt: datetime
}

type BatchAck = {
  batchId: string,
  batchKey: string,
  readings: int
}

type Board = {
  sites: int,
  shipments: int,
  batches: int,
  excursions: int,
  dispositions: int,
  lostUnits: int,
  critical: int,
  major: int,
  minor: int,
  metrics: int
}

service Api : http {
  uses store: sql
  uses cache: kv(ttl: 604800s)
  uses events: queue
  uses files: blob
  uses analytics: olap(orderBy: "recordedAt", ttl: 365d)
  uses mail: mail
  uses auth: identity
  uses uuid: ids

  roles: logistics, quality, admin

  effects {
    allow store.insert, store.fetch, store.find, store.update, store.updateWhere,
          store.count, store.aggregate,
          cache.get, cache.set,
          events.publish,
          files.put, files.get, files.getBytes,
          analytics.select,
          mail.send,
          auth.actor,
          uuid.new
    deny net, fs, exec
  }

  rules {
    unique Site.email
    unique Excursion.batchId
    unique Disposition.shipmentId
    index Shipment.siteId
    index Batch.shipmentId
    index Batch.state
    index Excursion.shipmentId
  }

  contract {
    public op ping() -> { ok: bool } {
      route: "GET /v1/ping"
      status: 200
      errors: none
      post: result.ok
    }

    auth op registerSite(name: string) -> Site {
      route: "POST /v1/sites"
      roles: logistics
      status: 201
      effects: store.fetch, store.insert, auth.actor
      errors: Unauthorized, Forbidden, Invalid, Conflict
      post: result.id != null
      on error Unauthorized: name != null
      on error Forbidden: name != null
      on error Invalid: name != null
      on error Conflict: name != null
    }

    auth op site() -> Site {
      route: "GET /v1/site"
      roles: logistics
      status: 200
      effects: store.fetch, auth.actor
      errors: Unauthorized, Forbidden, NotFound
      post: result.id != null
      on error Unauthorized: result != null
      on error Forbidden: result != null
      on error NotFound: result != null
    }

    auth op createShipment(lotCode: string, product: string,
                           minTempX10: int, maxTempX10: int,
                           units: int) -> Shipment {
      route: "POST /v1/shipments"
      roles: logistics
      status: 201
      effects: store.fetch, store.insert, files.put, auth.actor, uuid.new
      errors: Unauthorized, Forbidden, NotFound, Invalid
      post: result.id != null
      on error Unauthorized: lotCode != null
      on error Forbidden: lotCode != null
      on error NotFound: lotCode != null
      on error Invalid: lotCode != null
    }

    auth op shipment(shipmentId: string) -> Shipment {
      route: "GET /v1/shipments/:shipmentId"
      roles: logistics, quality, admin
      status: 200
      effects: store.fetch, auth.actor
      errors: Unauthorized, Forbidden, NotFound
      post: result.id != null
      on error Unauthorized: shipmentId != null
      on error Forbidden: shipmentId != null
      on error NotFound: shipmentId != null
    }

    auth op shipments() -> list<Shipment> {
      route: "GET /v1/shipments"
      roles: quality, admin
      status: 200
      effects: store.find, auth.actor
      errors: Unauthorized, Forbidden
      post: result != null
      on error Unauthorized: result != null
      on error Forbidden: result != null
    }

    // Accepts NDJSON sensor segments: one object per line with tempX10 and
    // minutes. The text is stored in S3 and reading_batch wakes the Go worker.
    auth op submitBatch(shipmentId: string, sensorId: string,
                        readings: string) -> BatchAck {
      route: "POST /v1/shipments/:shipmentId/batches"
      roles: logistics
      status: 201
      effects: store.fetch, store.insert, files.put, events.publish,
              auth.actor, uuid.new
      errors: Unauthorized, Forbidden, NotFound, Invalid
      post: result.readings > 0
      on error Unauthorized: shipmentId != null
      on error Forbidden: shipmentId != null
      on error NotFound: shipmentId != null
      on error Invalid: shipmentId != null
    }

    auth op batch(batchId: string) -> Batch {
      route: "GET /v1/batches/:batchId"
      roles: logistics, quality, admin
      status: 200
      effects: store.fetch, auth.actor
      errors: Unauthorized, Forbidden, NotFound
      post: result.id != null
      on error Unauthorized: batchId != null
      on error Forbidden: batchId != null
      on error NotFound: batchId != null
    }

    auth op batchCsv(batchId: string) -> bytes {
      route: "GET /v1/batches/:batchId/assessment.csv"
      roles: quality, admin
      file: "text/csv", "assessment.csv"
      effects: store.fetch, files.getBytes, auth.actor
      errors: Unauthorized, Forbidden, NotFound
      post: result != null
      on error Unauthorized: batchId != null
      on error Forbidden: batchId != null
      on error NotFound: batchId != null
    }

    auth op board() -> Board {
      route: "GET /v1/board"
      roles: admin
      status: 200
      effects: store.count, store.aggregate, analytics.select, auth.actor
      errors: Unauthorized, Forbidden
      post: result.shipments >= 0
      on error Unauthorized: result != null
      on error Forbidden: result != null
    }

    // Quality signs the disposition after all assessments: release or destroy.
    auth op resolve(shipmentId: string, decision: string,
                    note: string) -> Disposition {
      route: "POST /v1/shipments/:shipmentId/disposition"
      roles: quality, admin
      status: 200
      effects: store.fetch, store.find, store.insert, store.update,
              mail.send, auth.actor, uuid.new
      errors: Unauthorized, Forbidden, NotFound, Invalid, Conflict
      post: result.id != null
      on error Unauthorized: shipmentId != null
      on error Forbidden: shipmentId != null
      on error NotFound: shipmentId != null
      on error Invalid: shipmentId != null
      on error Conflict: shipmentId != null
    }

    // Python assessed a batch; Node fences the row and records the excursion.
    job postAssessment(batchId: string, shipmentId: string, sensorId: string,
                       readings: int, minTempX10: int, maxTempX10: int,
                       excursionMinutes: int, limitMinX10: int,
                       limitMaxX10: int, units: int, lotCode: string,
                       lostUnits: int, severity: string, reason: string,
                       summaryKey: string, csvKey: string) {
      on: events.assessment_ready
      retry: 3
      effects: store.find, store.fetch, store.insert, store.update,
              store.updateWhere, mail.send
      errors: none
    }
  }
}

// Reads the shipment snapshot and the NDJSON batch from S3, computes min/max,
// minutes outside the window and the reason, writes checked/<batchId>.json and
// publishes batch_checked for the Python assessor.
service Ingest : http {
  language: go
  uses events: queue
  uses files: blob

  effects {
    allow events.publish, files.get, files.put
  }

  contract {
    public op ping() -> { ok: bool } {
      route: "GET /v1/ping"
      status: 200
      errors: none
      post: result.ok
    }

    job ingestBatch(batchId: string, shipmentId: string, sensorId: string,
                    batchKey: string) {
      on: events.reading_batch
      retry: 3
      effects: events.publish, files.get, files.put
      errors: none
    }
  }
}

// Turns the checked summary into lost units, severity, assessment JSON and
// CSV in S3, appends a ColdMetric row to ClickHouse and publishes
// assessment_ready for the Node consumer.
service Assessor : http {
  language: python
  uses events: queue
  uses files: blob
  uses analytics: olap(orderBy: "recordedAt")

  effects {
    allow events.publish, files.get, files.put, analytics.append
  }

  contract {
    public op ping() -> { ok: bool } {
      route: "GET /v1/ping"
      status: 200
      errors: none
      post: result.ok
    }

    job assessBatch(batchId: string, shipmentId: string, sensorId: string,
                    readings: int, minTempX10: int, maxTempX10: int,
                    excursionMinutes: int, limitMinX10: int,
                    limitMaxX10: int, units: int, lotCode: string,
                    summaryKey: string, reason: string) {
      on: events.batch_checked
      retry: 3
      effects: events.publish, files.get, files.put, analytics.append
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
  bind mail -> mailpit
  bind auth -> keycloak(host: "idp", import: "realm.json")
  bind uuid -> local
  deploy docker
}

module metric_lake @0.1.0 {
  meta {
    owner: "@genry"
    status: draft
    since: "2026-11-19"
  }
}

use capability arcod.std.sql @1
use capability arcod.std.queue @1
use capability arcod.std.blob @1
use capability arcod.std.olap @1
use capability arcod.std.ids @1

type BatchId = uuid
type ExportId = uuid
type Stamp = string

// One raw measurement. The exact instant and its minute slot both live in
// ClickHouse: the column store owns retention and the range scan, and the
// rollup job only checks monitors against the batch.
type Sample = {
  ts: datetime,
  value: float
}

// A client batch. (metric, idem) is the idempotency key.
type Batch = {
  id: BatchId,
  metric: string,
  idem: string,
  cnt: int,
  status: string,
  first: datetime,
  last: datetime,
  receivedAt: datetime
}

// One row in the column store. slot is the minute bucket; ts is the instant.
type SampleEvent = {
  id: uuid,
  batchId: BatchId,
  metric: string,
  slot: Stamp,
  ts: datetime,
  value: float
}

type Monitor = {
  id: uuid,
  metric: string,
  threshold: float,
  updatedAt: datetime
}

type Alert = {
  id: uuid,
  metric: string,
  slot: Stamp,
  hi: float,
  threshold: float,
  sentAt: datetime
}

type AlertAck = { ok: boolean, ref: string }

type ExportRec = {
  id: ExportId,
  metric: string,
  from: Stamp,
  to: Stamp,
  objectKey: string,
  lines: int,
  bytes: int,
  createdAt: datetime
}

type ExportBundle = { rec: ExportRec, body: string }

type Receipt = {
  batchId: BatchId,
  accepted: int,
  duplicate: bool,
  first: datetime,
  last: datetime
}

type SeriesPoint = {
  slot: Stamp,
  cnt: int,
  total: float,
  lo: float,
  hi: float,
  mean: float
}

type Series = {
  metric: string,
  from: Stamp,
  to: Stamp,
  step: int,
  points: list<SeriesPoint>,
  missing: int,
  total: int
}

type Sweep = {
  horizonHours: int,
  cutoff: Stamp,
  points: int,
  batches: int,
  report: string,
  at: datetime
}

// Somebody else's alerting endpoint: we know the address and the payload only.
external service Alerter : http {
  contract {
    op notify(alert: Alert) -> AlertAck {
      route: "POST /v1/alerts"
    }
  }
}

error Invalid
error NotFound
error Conflict

service MetricLake : http {
  uses store: sql(ttl: 2592000s)
  uses events: queue
  uses analytics: olap(orderBy: "ts", ttl: 30d)
  uses archive: blob
  uses uuid: ids

  effects {
    allow store.insert, store.fetch, store.update, store.find, store.remove,
          uuid.new, events.publish, events.publishLater,
          archive.put, archive.get,
          analytics.append, analytics.select,
          Alerter.notify
    deny net, fs, exec
  }

  rules {
    unique Batch.(metric, idem)
    unique Monitor.metric
  }

  contract {
    // Raw samples land in ClickHouse in the request; the batch row is the
    // idempotency fact, and the queue only asks for a monitor check.
    public op ingest(metric: string, idem: string, samples: list<Sample>) -> Receipt {
      route: "POST /v1/metrics/:metric/points"
      effects: store.find, store.insert, analytics.append, uuid.new, events.publishLater
      errors: Invalid, Conflict
      post: result != null
      on error Invalid: metric != null
      on error Conflict: metric != null
    }

    // One range scan over the column store, then a step rollup in the body.
    public op series(metric: string, from: Stamp, to: Stamp, step: int = 60) -> Series {
      route: "GET /v1/metrics/:metric/series"
      effects: analytics.select
      errors: Invalid, NotFound
      post: result != null
      on error Invalid: metric != null
      on error NotFound: metric != null
    }

    public op setMonitor(metric: string, threshold: float) -> Monitor {
      route: "PUT /v1/metrics/:metric/monitor"
      effects: store.find, store.insert, store.update, uuid.new
      errors: Invalid, Conflict
      post: result != null
      on error Invalid: metric != null
      on error Conflict: metric != null
    }

    public op publishExport(metric: string, from: Stamp, to: Stamp) -> ExportRec {
      route: "POST /v1/metrics/:metric/export"
      effects: analytics.select, store.insert, archive.put, uuid.new
      errors: Invalid, NotFound
      post: result != null
      on error Invalid: metric != null
      on error NotFound: metric != null
    }

    public op getExport(id: ExportId) -> ExportBundle {
      route: "GET /v1/exports/:id"
      effects: store.fetch, archive.get
      errors: NotFound
      post: result != null
      on error NotFound: id != null
    }

    // Retention is the ClickHouse TTL. Sweep reports how many raw rows are
    // already past the horizon and removes the control rows (Batch) that
    // point at them; a returned point count is not a deleted count. The manual
    // route stays for operators; the runtime runs the same body nightly.
    public op sweep(horizonHours: int = 24) -> Sweep {
      route: "POST /v1/admin/sweep"
      effects: analytics.select, store.find, store.remove, archive.put
      errors: Invalid
      post: result != null
      on error Invalid: horizonHours != null
    }

    public op stats(metric: string) -> Series {
      route: "GET /v1/metrics/:metric/stats"
      effects: analytics.select
      errors: NotFound
      post: result != null
      on error NotFound: metric != null
    }

    // The nightly retention pass is scheduled by the runtime itself: no
    // external runner has to remember the admin route.
    job retention() {
      cron: "0 3 * * *"
      effects: analytics.select, store.find, store.remove, archive.put
      errors: none
    }

    // The consumer checks one accepted batch against the monitor. The raw
    // rows are already in ClickHouse; this job does not fold buckets.
    job rollup(batchId: BatchId) {
      on: events.rollup
      retry: 2
      effects: store.fetch, store.find, store.update, store.insert, analytics.select, uuid.new, Alerter.notify
      errors: none
    }
  }
}

environment dev {
  bind store -> mysql(host: "db", port: 3306)
  bind events -> redis(host: "queue", port: 6379)
  bind analytics -> clickhouse
  bind archive -> s3(host: "s3", port: 9000)
  bind uuid -> local
  bind Alerter -> endpoint(url: "http://localhost:9099")
  deploy docker
}

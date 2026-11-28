module sales_warehouse @0.1.0 {
  meta {
    owner: "@genry"
    status: "draft"
    since: "2026-11-28"
  }
}

use capability arcod.std.sql @1
use capability arcod.std.queue @1
use capability arcod.std.blob @1
use capability arcod.std.olap @1
use capability arcod.std.ids @1

type UploadId = uuid
type Csv = bytes(min: 1, max: 1mb)

// One upload is the control row: the CSV itself lives in object storage under
// key, and the row says how far the consumer got. lines/failed are the parse
// outcome, not guesses: a retried job rewrites them.
type Upload = {
  id: UploadId,
  key: string,
  name: string,
  status: string,
  size: int,
  lines: int,
  failed: int,
  createdAt: int,
  doneAt: int?
}

// The analytical row. amount is integer cents, and at is the datetime column
// the table is sorted and expired by, so the DDL never guesses.
type OrderEvent = {
  id: string,
  uploadId: string,
  orderId: string,
  region: string,
  amount: int,
  at: datetime
}

type RegionRow = {
  region: string,
  orders: int,
  revenue: int
}

type Report = {
  uploadId: string,
  regions: int,
  orders: int,
  revenue: int,
  rows: list<RegionRow>
}

type Export = {
  key: string,
  rows: int
}

type CsvReply = {
  name: string,
  type: string,
  body: Csv
}

error Invalid
error NotFound

service SalesWarehouse : http {
  uses store: sql(ttl: 31536000s)
  uses tasks: queue
  uses files: blob
  uses events: olap(orderBy: "at", ttl: 90d)
  uses uuid: ids

  effects {
    allow store.insert, store.fetch, store.update, tasks.publish, files.put, files.get, events.append, events.select, uuid.new
  }

  contract {
    // The upload is stored first and processed by the consumer: an HTTP body
    // never holds a transaction open while a million rows travel to ClickHouse.
    public op submit(name: string, body: Csv) -> Upload {
      route: "POST /v1/uploads"
      effects: store.insert, files.put, tasks.publish, uuid.new
      errors: Invalid
      post: result.id != null
      on error Invalid: name != null
    }

    public op upload(id: UploadId) -> Upload {
      route: "GET /v1/uploads/:id"
      effects: store.fetch
      errors: NotFound
      post: result.id != null
      on error NotFound: id != null
    }

    // The typed path: no SQL in the body, columns and metrics are checked
    // against OrderEvent before a byte reaches ClickHouse.
    public op report(id: UploadId) -> Report {
      route: "GET /v1/uploads/:id/report"
      effects: store.fetch, events.select
      errors: NotFound
      post: result.uploadId != null
      on error NotFound: id != null
    }

    // The report becomes one CSV row set in S3; the key is derived from the
    // upload, so exporting twice overwrites rather than litters.
    public op exportReport(id: UploadId) -> Export {
      route: "POST /v1/uploads/:id/export"
      effects: store.fetch, events.select, files.put
      errors: NotFound
      post: result.key != null
      on error NotFound: id != null
    }

    public op exportFile(id: UploadId) -> CsvReply {
      route: "GET /v1/uploads/:id/export.csv"
      effects: store.fetch, files.get
      errors: NotFound
      post: result.body != null
      on error NotFound: id != null
    }

    // Test helper: publish the same upload again. Append is at-least-once, so
    // the report must count orders with distinct and stay honest.
    public op reingest(id: UploadId) -> Upload {
      route: "POST /v1/admin/reingest/:id"
      effects: store.fetch, store.update, tasks.publish
      errors: NotFound
      post: result.id != null
      on error NotFound: id != null
    }

    // Read the CSV, append one OrderEvent per valid line, record the outcome.
    // Bad lines are counted and skipped; a missing object leaves the upload
    // failed instead of retrying forever.
    job ingest(uploadId: string) {
      on: tasks.ingest
      retry: 2
      effects: store.fetch, store.update, files.get, events.append
      errors: none
    }
  }
}

environment dev {
  bind store -> mysql(host: "db", port: 3306)
  bind tasks -> redis(host: "queue", port: 6379)
  bind files -> s3(host: "s3", port: 9000)
  bind events -> clickhouse
  bind uuid -> local
  deploy docker
}

module royaltyclearing @0.1.0 {
  meta {
    owner: "@genry"
    status: draft
    since: "2026-12-14"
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

// A music royalty clearing house. Labels register works with their writer and
// publisher splits; a distributor uploads a usage CSV for a period; the Go
// guard validates every row against the rate card frozen at upload; the Python
// settler turns plays into writer/publisher statements; Node records them,
// mails the payees, reports the period to the collection society and writes
// the period to ClickHouse for the dashboard.
//
//   Api (Node)        the door and the only SQL writer: works, batches,
//                     statements, period runs. It freezes the rate card into
//                     S3, mails statements and calls the society.
//   UsageGuard (Go)   consumer on usage_uploaded: reads the raw CSV and the
//                     rate card from S3, validates ISRC/plays/territory,
//                     aggregates matched lines into a manifest and answers
//                     usage_validated (or usage_rejected).
//   Settler (Python)  consumer on usage_validated: splits the gross by the
//                     registered basis points, merges the period, writes the
//                     statements JSON and CSV to S3 and answers
//                     settlement_ready.
//
// External systems: PostgreSQL, Redis (queue + kv), MinIO/S3, Keycloak,
// Mailpit, ClickHouse and the collection-society mock. Seven.

error Unauthorized status 401
error Forbidden status 403
error NotFound status 404
error Invalid status 400
error Conflict status 409
error Unavailable status 503

type Work = {
  id: string,
  isrc: string,
  title: string,
  writer: string,
  writerEmail: email,
  publisher: string,
  publisherEmail: email,
  writerBps: int,
  publisherBps: int,
  state: string,
  createdAt: datetime
}

type WorkView = {
  id: string,
  isrc: string,
  title: string,
  writer: string,
  writerEmail: email,
  publisher: string,
  publisherEmail: email,
  writerBps: int,
  publisherBps: int,
  state: string,
  createdAt: datetime
}

type Batch = {
  id: string,
  period: string,
  clientBatchId: string,
  sourceKey: string,
  ratesKey: string,
  lineCount: int,
  included: int,
  unmatched: int,
  rejected: int,
  grossCents: int,
  distributorEmail: email,
  state: string,
  createdAt: datetime
}

type BatchView = {
  id: string,
  period: string,
  clientBatchId: string,
  lineCount: int,
  included: int,
  unmatched: int,
  rejected: int,
  grossCents: int,
  state: string,
  createdAt: datetime
}

type Statement = {
  id: string,
  period: string,
  payee: email,
  role: string,
  amountCents: int,
  plays: int,
  state: string,
  createdAt: datetime
}

type StatementView = {
  id: string,
  period: string,
  payee: email,
  role: string,
  amountCents: int,
  plays: int,
  state: string,
  createdAt: datetime
}

type PeriodRun = {
  id: string,
  period: string,
  totalCents: int,
  statementCount: int,
  lineCount: int,
  societyRef: string,
  state: string,
  createdAt: datetime
}

// The analytical row Node writes after a period closes: one payee's share.
type RoyaltyMetric = {
  id: string,
  period: string,
  payee: string,
  role: string,
  amountCents: int,
  plays: int,
  at: datetime
}

type Board = {
  works: int,
  batches: int,
  statements: int,
  totalCents: int,
  metrics: int,
  plays: int
}

// The collection society this system does not own. A 5xx is an outage the
// consumer retries; an accepted report carries the society reference.
type SocietyAck = {
  accepted: bool,
  reference: string,
  reason: string
}

external service SocietyGateway : http {
  contract {
    op report(period: string, totalCents: int, statementCount: int, reference: string) -> SocietyAck {
      route: "POST /v1/reports"
    }
  }
}

service Api : http {
  uses store: sql
  uses events: queue
  uses cache: kv
  uses files: blob
  uses mail: mail
  uses auth: identity
  uses analytics: olap(orderBy: "at")
  uses uuid: ids

  roles: label, distributor, accountant

  effects {
    allow store.insert, store.fetch, store.find, store.update, store.count,
          store.aggregate,
          events.publish, cache.get, cache.set, cache.claim, cache.release,
          files.getBytes, files.putBytes, files.put, mail.send, auth.actor,
          analytics.select, analytics.append, uuid.new,
          SocietyGateway.report
    deny net, fs, exec
  }

  rules {
    unique Work.isrc
    unique Batch.clientBatchId
    unique Statement.(period, payee, role)
    unique PeriodRun.period
    index Batch.period
    index Statement.period
  }

  contract {
    public op ping() -> { ok: bool } {
      route: "GET /v1/ping"
      status: 200
      errors: none
      post: result.ok
    }

    // A label registers a work once. The two shares are basis points and must
    // add to 10000, so the settler never invents a remainder.
    auth op registerWork(isrc: string, title: string, writer: string, writerEmail: email,
                         publisher: string, publisherEmail: email, writerBps: int) -> WorkView {
      route: "POST /v1/works"
      roles: label
      status: 201
      effects: store.insert, auth.actor, uuid.new
      errors: Unauthorized, Forbidden, Invalid, Conflict
      post: result.id != null
      on error Unauthorized: isrc != null
      on error Forbidden: isrc != null
      on error Invalid: title != null
      on error Conflict: isrc != null
    }

    public op work(isrc: string) -> WorkView {
      route: "GET /v1/works/:isrc"
      status: 200
      effects: store.find
      errors: NotFound
      post: result.isrc != null
      on error NotFound: isrc != null
    }

    // The distributor uploads the raw usage CSV. Node freezes the rate card
    // (ISRC -> payees and basis points) beside the object, so the guard and
    // the settler never read SQL.
    auth op createBatch(period: string, clientBatchId: string, filename: string,
                        content: bytes(min: 1, max: 2mb)) -> BatchView {
      route: "POST /v1/batches"
      roles: distributor
      status: 201
      effects: store.find, store.insert, store.fetch, files.putBytes, files.put,
              events.publish, auth.actor, uuid.new
      errors: Unauthorized, Forbidden, Invalid, Conflict, Unavailable
      post: result.id != null
      on error Unauthorized: period != null
      on error Forbidden: period != null
      on error Invalid: content != null
      on error Conflict: clientBatchId != null
      on error Unavailable: period != null
    }

    auth op batch(batchId: string) -> BatchView {
      route: "GET /v1/batches/:batchId"
      roles: distributor, accountant
      status: 200
      effects: store.fetch, auth.actor
      errors: Unauthorized, Forbidden, NotFound
      post: result.id != null
      on error Unauthorized: batchId != null
      on error Forbidden: batchId != null
      on error NotFound: batchId != null
    }

    auth op statements(period: string) -> list<StatementView> {
      route: "GET /v1/statements"
      roles: distributor, accountant
      status: 200
      effects: store.find, auth.actor
      errors: Unauthorized, Forbidden
      post: result != null
      on error Unauthorized: period != null
      on error Forbidden: period != null
    }

    // One period CSV, exactly what the settler wrote to S3.
    auth op statementFile(period: string) -> bytes {
      route: "GET /v1/periods/:period/statement.csv"
      roles: distributor, accountant
      file: "text/csv", "royalties.csv"
      effects: store.find, files.getBytes, auth.actor
      errors: Unauthorized, Forbidden, NotFound
      post: result != null
      on error Unauthorized: period != null
      on error Forbidden: period != null
      on error NotFound: period != null
    }

    auth op board() -> Board {
      route: "GET /v1/board"
      roles: accountant
      status: 200
      effects: store.count, store.aggregate, analytics.select, auth.actor
      errors: Unauthorized, Forbidden
      post: result.works >= 0
      on error Unauthorized: result != null
      on error Forbidden: result != null
    }

    // Python settled the period. Record each statement once, mail the payee,
    // report the period to the society, write the metrics and close the
    // batches. A redelivery after the run is reported is a no-op.
    job announceSettlement(period: string, statementsKey: string, csvKey: string,
                           totalCents: int, statementCount: int, lineCount: int,
                           included: int, unmatched: int, grossCents: int) {
      on: events.settlement_ready
      retry: 3
      effects: store.find, store.insert, store.update, files.getBytes,
              mail.send, analytics.append, SocietyGateway.report
      errors: none
    }

    // The Go guard refused the file (bad header, unreadable object). The
    // distributor sees why and can upload a corrected batch.
    job markRejected(batchId: string, reason: string) {
      on: events.usage_rejected
      retry: 3
      effects: store.fetch, store.update, mail.send
      errors: none
    }
  }
}

// The guard owns no table. It reads two S3 objects, validates the CSV and
// writes the matched manifest; a rejected file never reaches the settler.
service UsageGuard : http {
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

    job validate(batchId: string, period: string, csvKey: string, ratesKey: string) {
      on: events.usage_uploaded
      retry: 3
      effects: events.publish, files.get, files.put
      errors: none
    }
  }
}

// The settler owns no table. It reads the manifest and the rate card, splits
// the money, and writes the period statement objects. A repeated batch id is
// merged once, so a redelivered message cannot pay a work twice.
service Settler : http {
  language: python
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

    job settle(batchId: string, period: string, manifestKey: string, ratesKey: string,
               included: int, unmatched: int) {
      on: events.usage_validated
      retry: 3
      effects: events.publish, files.get, files.put
      errors: none
    }
  }
}

environment dev {
  bind store -> postgres(host: "db", port: 5432)
  bind events -> redis(host: "queue", port: 6379)
  bind cache -> redis(host: "queue", port: 6379)
  bind files -> s3(host: "s3", port: 9000)
  bind mail -> mailpit
  bind auth -> keycloak(host: "idp", import: "realm.json")
  bind analytics -> clickhouse(host: "olap", port: 8123)
  bind uuid -> local
  bind SocietyGateway -> endpoint(url: "http://society:9096")
  deploy docker
}

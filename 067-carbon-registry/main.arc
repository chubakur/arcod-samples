module carbon_registry @0.1.0 {
  meta {
    owner: "@genry"
    status: "draft"
    since: "2026-12-02"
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

// CarbonRegistry: issuance, transfer and retirement of carbon credits.
//
//   Api (Node)     the only public door: Keycloak sign-in, ownership checks,
//                  the attestation object in S3, the ASYNC steps, the archive
//                  in ClickHouse and the letters.
//   Ledger (Python) the system of record: it owns Postgres and is the only
//                  SQL writer in the module. Every durable invariant (a serial
//                  range is issued once, a tonne is retired once) is a
//                  conditional UPDATE inside a Python body.
//   Guard (Go)      the serial verifier: it reads the attestation object the
//                  Node API wrote to S3, checks the declared range block by
//                  block against the ranges already registered in Redis, and
//                  answers on a queue topic.
//
// Three runtimes, one Postgres writer, six external systems (Postgres, Redis,
// S3, ClickHouse, Keycloak, Mailpit) and three background consumers.

type Project = {
  id: string,
  ownerId: string,
  ownerEmail: email,
  name: string,
  code: string,
  country: string,
  methodology: string,
  createdAt: datetime
}

// A batch is one vintage of one project: a contiguous serial block. The
// serial range is the identity of the tonne; a second batch may never claim
// a serial another batch already holds.
type Batch = {
  id: string,
  projectId: string,
  vintage: int,
  quantity: int,
  available: int,
  serialStart: int,
  serialEnd: int,
  status: string,
  attestationKey: string = "",
  verdict: string = "",
  reason: string = "",
  createdAt: datetime,
  activatedAt: datetime?
}

type Holding = {
  id: string,
  batchId: string,
  holder: string,
  quantity: int,
  updatedAt: datetime
}

type Movement = {
  id: string,
  batchId: string,
  kind: string,
  fromHolder: string,
  toHolder: string,
  quantity: int,
  note: string,
  createdAt: datetime
}

type Retirement = {
  id: string,
  batchId: string,
  beneficiary: string,
  quantity: int,
  note: string,
  certificateKey: string = "",
  createdAt: datetime
}

// The append-only lake row. ClickHouse keeps what happened to a tonne even
// when the Postgres row is later updated.
type Activity = {
  id: string,
  kind: string,
  projectId: string,
  batchId: string,
  quantity: int,
  holder: string,
  at: string
}

type ProjectStats = {
  projectId: string,
  issued: int,
  available: int,
  retired: int,
  batches: int,
  activeBatches: int
}

type HoldingsView = {
  batchId: string,
  items: list<Holding>,
  total: int
}

type BatchView = {
  project: Project,
  batch: Batch,
  movements: list<Movement>,
  retirements: list<Retirement>
}

type ActivityView = {
  projectId: string,
  retired: int,
  transferred: int,
  rows: int
}

// The internal contract of the Python ledger. It is not published: only the
// Node API reaches it, and only from inside the compose network.
external service LedgerApi : http {
  contract {
    op createProject(name: string, code: string, country: string, methodology: string, ownerId: string, ownerEmail: email) -> Project {
      route: "POST /v1/projects"
    }
    op project(projectId: string) -> Project {
      route: "GET /v1/projects/:projectId"
    }
    op issueBatch(projectId: string, vintage: int, quantity: int, holder: string) -> Batch {
      route: "POST /v1/projects/:projectId/batches"
    }
    op setAttestation(batchId: string, attestationKey: string) -> Batch {
      route: "POST /v1/batches/:batchId/attestation"
    }
    op activateBatch(batchId: string, verdict: string, reason: string) -> Batch {
      route: "POST /v1/batches/:batchId/activate"
    }
    op transfer(batchId: string, fromHolder: string, toHolder: string, quantity: int, note: string) -> Movement {
      route: "POST /v1/batches/:batchId/transfers"
    }
    op retire(batchId: string, holder: string, beneficiary: string, quantity: int, note: string) -> Retirement {
      route: "POST /v1/batches/:batchId/retirements"
    }
    op batch(batchId: string) -> BatchView {
      route: "GET /v1/batches/:batchId"
    }
    op holdings(batchId: string) -> HoldingsView {
      route: "GET /v1/batches/:batchId/holdings"
    }
    op stats(projectId: string) -> ProjectStats {
      route: "GET /v1/projects/:projectId/stats"
    }
    op retirement(retirementId: string) -> Retirement {
      route: "GET /v1/retirements/:retirementId"
    }
    op setCertificate(retirementId: string, certificateKey: string) -> Retirement {
      route: "POST /v1/retirements/:retirementId/certificate"
    }
  }
}

error Unauthorized
error Invalid
error NotFound
error Forbidden
error Conflict
error Unavailable

// The public API. It holds no durable row of its own: every read and write of
// the ledger goes through LedgerApi, and the asynchronous work happens in jobs.
service Api : http {
  uses files: blob
  uses analytics: olap(orderBy: "at", ttl: 365d)
  uses events: queue
  uses mail: mail
  uses auth: identity
  uses uuid: ids

  effects {
    allow files.putBytes, files.getBytes,
          analytics.append, analytics.select,
          events.publish,
          mail.send, auth.actor, uuid.new,
          LedgerApi.createProject, LedgerApi.project, LedgerApi.issueBatch,
          LedgerApi.setAttestation, LedgerApi.activateBatch,
          LedgerApi.transfer, LedgerApi.retire,
          LedgerApi.batch, LedgerApi.holdings, LedgerApi.stats,
          LedgerApi.retirement, LedgerApi.setCertificate
    deny net, fs, exec
  }

  contract {
    public op ping() -> { ok: bool } {
      route: "GET /v1/ping"
      status: 200
      errors: none
      post: result.ok
    }

    // The owner is the verified caller, never a body field: ownerId and
    // ownerEmail both come from the token, so the address the letters go to is
    // the one the identity provider asserted. Unavailable means the token was
    // signed without an address and there is nobody to write to.
    auth op createProject(name: string, code: string, country: string, methodology: string) -> Project {
      route: "POST /v1/projects"
      status: 201
      errors: Unauthorized, Invalid, Conflict, Unavailable
      post: result.id != null
      on error Unauthorized: code != null
      on error Invalid: code != null
      on error Conflict: code != null
      on error Unavailable: code != null
    }

    // Issuing a batch is asynchronous: the row is pending, the attestation
    // object is in S3, the Go guard owns the verdict.
    auth op issueBatch(projectId: string, vintage: int, quantity: int) -> Batch {
      route: "POST /v1/projects/:projectId/batches"
      status: 202
      errors: Unauthorized, Invalid, NotFound, Forbidden, Conflict
      post: result.status != null
      on error Unauthorized: projectId != null
      on error Invalid: quantity != null
      on error NotFound: projectId != null
      on error Forbidden: projectId != null
      on error Conflict: projectId != null
    }

    auth op batch(batchId: string) -> BatchView {
      route: "GET /v1/batches/:batchId"
      status: 200
      errors: Unauthorized, NotFound, Forbidden
      post: result.batch.id != null
      on error Unauthorized: batchId != null
      on error NotFound: batchId != null
      on error Forbidden: batchId != null
    }

    // The source holder is the signed-in organisation, never a body field.
    auth op transfer(batchId: string, toHolder: string, quantity: int, note: string) -> Movement {
      route: "POST /v1/batches/:batchId/transfers"
      status: 201
      errors: Unauthorized, Invalid, NotFound, Forbidden, Conflict
      post: result.id != null
      on error Unauthorized: batchId != null
      on error Invalid: quantity != null
      on error NotFound: batchId != null
      on error Forbidden: batchId != null
      on error Conflict: quantity != null
    }

    auth op retire(batchId: string, beneficiary: string, quantity: int, note: string) -> Retirement {
      route: "POST /v1/batches/:batchId/retirements"
      status: 201
      errors: Unauthorized, Invalid, NotFound, Forbidden, Conflict
      post: result.id != null
      on error Unauthorized: batchId != null
      on error Invalid: beneficiary != null
      on error NotFound: batchId != null
      on error Forbidden: batchId != null
      on error Conflict: quantity != null
    }

    auth op holdings(batchId: string) -> HoldingsView {
      route: "GET /v1/batches/:batchId/holdings"
      status: 200
      errors: Unauthorized, NotFound, Forbidden
      post: result.batchId != null
      on error Unauthorized: batchId != null
      on error NotFound: batchId != null
      on error Forbidden: batchId != null
    }

    auth op stats(projectId: string) -> ProjectStats {
      route: "GET /v1/projects/:projectId/stats"
      status: 200
      errors: Unauthorized, NotFound, Forbidden
      post: result.projectId != null
      on error Unauthorized: projectId != null
      on error NotFound: projectId != null
      on error Forbidden: projectId != null
    }

    // The certificate is written by the certify job a moment after the
    // retirement row exists; a race answers Unavailable, not a 500.
    auth op certificate(retirementId: string) -> bytes {
      route: "GET /v1/retirements/:retirementId/certificate"
      status: 200
      errors: Unauthorized, NotFound, Forbidden, Unavailable
      file: "text/plain; charset=utf-8", "certificate.txt"
      post: result != null
      on error Unauthorized: retirementId != null
      on error NotFound: retirementId != null
      on error Forbidden: retirementId != null
      on error Unavailable: retirementId != null
    }

    // What ClickHouse actually holds: the async archive is what is read here.
    auth op activity(projectId: string) -> ActivityView {
      route: "GET /v1/projects/:projectId/activity"
      status: 200
      errors: Unauthorized, NotFound, Forbidden
      post: result.projectId != null
      on error Unauthorized: projectId != null
      on error NotFound: projectId != null
      on error Forbidden: projectId != null
    }

    // Guard verdict -> activate or reject the batch -> letter to the owner.
    job finish(batchId: string, verdict: string, reason: string) {
      on: events.batch_guard
      retry: 3
      effects: LedgerApi.batch, LedgerApi.activateBatch, mail.send
      errors: none
    }

    // The lake row of one transfer or retirement.
    job recordActivity(kind: string, projectId: string, batchId: string, quantity: int, holder: string, at: string) {
      on: events.activity
      retry: 3
      effects: analytics.append, uuid.new
      errors: none
    }

    // After the retirement row: a certificate in S3, its key in Postgres, a
    // letter to the beneficiary. A retried message overwrites the same object.
    job certify(retirementId: string, projectId: string, batchId: string, beneficiary: string, quantity: int) {
      on: events.certify
      retry: 3
      effects: LedgerApi.batch, LedgerApi.setCertificate,
              files.putBytes, mail.send
      errors: none
    }
  }
}

// The system of record. Python is the only SQL writer in the module, so the
// two-migration race (issue #89) has no second writer to race with.
service Ledger : http {
  language: python
  uses store: sql(ttl: 31536000s)
  uses events: queue
  uses uuid: ids

  effects {
    allow store.insert, store.fetch, store.find, store.update,
          store.updateWhere, store.count, store.aggregate,
          uuid.new, events.publish
    deny net, fs, exec
  }

  rules {
    unique Project.code
    unique Batch.(projectId, vintage, serialStart)
    index Batch.projectId
    index Holding.batchId
    index Retirement.batchId
  }

  contract {
    public op ping() -> { ok: bool } {
      route: "GET /v1/ping"
      status: 200
      errors: none
      post: result.ok
    }

    public op createProject(name: string, code: string, country: string, methodology: string, ownerId: string, ownerEmail: email) -> Project {
      route: "POST /v1/projects"
      status: 201
      errors: Invalid, Conflict
      post: result.id != null
      on error Invalid: code != null
      on error Conflict: code != null
    }

    public op project(projectId: string) -> Project {
      route: "GET /v1/projects/:projectId"
      status: 200
      errors: NotFound
      post: result.id != null
      on error NotFound: projectId != null
    }

    public op issueBatch(projectId: string, vintage: int, quantity: int, holder: string) -> Batch {
      route: "POST /v1/projects/:projectId/batches"
      status: 201
      errors: Invalid, NotFound, Conflict
      post: result.id != null
      on error Invalid: quantity != null
      on error NotFound: projectId != null
      on error Conflict: projectId != null
    }

    public op setAttestation(batchId: string, attestationKey: string) -> Batch {
      route: "POST /v1/batches/:batchId/attestation"
      status: 200
      errors: Invalid, NotFound
      post: result.id != null
      on error Invalid: batchId != null
      on error NotFound: batchId != null
    }

    public op activateBatch(batchId: string, verdict: string, reason: string) -> Batch {
      route: "POST /v1/batches/:batchId/activate"
      status: 200
      errors: Invalid, NotFound
      post: result.id != null
      on error Invalid: verdict != null
      on error NotFound: batchId != null
    }

    public op transfer(batchId: string, fromHolder: string, toHolder: string, quantity: int, note: string) -> Movement {
      route: "POST /v1/batches/:batchId/transfers"
      status: 201
      errors: Invalid, NotFound, Conflict
      post: result.id != null
      on error Invalid: quantity != null
      on error NotFound: batchId != null
      on error Conflict: quantity != null
    }

    public op retire(batchId: string, holder: string, beneficiary: string, quantity: int, note: string) -> Retirement {
      route: "POST /v1/batches/:batchId/retirements"
      status: 201
      errors: Invalid, NotFound, Conflict
      post: result.id != null
      on error Invalid: beneficiary != null
      on error NotFound: batchId != null
      on error Conflict: quantity != null
    }

    public op batch(batchId: string) -> BatchView {
      route: "GET /v1/batches/:batchId"
      status: 200
      errors: NotFound
      post: result.batch.id != null
      on error NotFound: batchId != null
    }

    public op holdings(batchId: string) -> HoldingsView {
      route: "GET /v1/batches/:batchId/holdings"
      status: 200
      errors: NotFound
      post: result.batchId != null
      on error NotFound: batchId != null
    }

    public op stats(projectId: string) -> ProjectStats {
      route: "GET /v1/projects/:projectId/stats"
      status: 200
      errors: NotFound
      post: result.projectId != null
      on error NotFound: projectId != null
    }

    public op retirement(retirementId: string) -> Retirement {
      route: "GET /v1/retirements/:retirementId"
      status: 200
      errors: NotFound
      post: result.id != null
      on error NotFound: retirementId != null
    }

    public op setCertificate(retirementId: string, certificateKey: string) -> Retirement {
      route: "POST /v1/retirements/:retirementId/certificate"
      status: 200
      errors: Invalid, NotFound
      post: result.id != null
      on error Invalid: retirementId != null
      on error NotFound: retirementId != null
    }
  }
}

// The serial guard. It has no HTTP contract beyond a probe: its work is a
// queue consumer that owns the "one serial, one batch" rule at the block level.
service Guard : http {
  language: go
  uses ranges: kv
  uses events: queue
  uses files: blob

  effects {
    allow ranges.get, ranges.set,
          events.publish,
          files.get
  }

  contract {
    public op ping() -> { ok: bool } {
      route: "GET /v1/ping"
      status: 200
      errors: none
      post: result.ok
    }

    job guard(batchId: string, projectId: string, serialStart: int, serialEnd: int, attestationKey: string) {
      on: events.batch_issue
      retry: 2
      effects: ranges.get, ranges.set, events.publish, files.get
      errors: none
    }
  }
}

environment dev {
  bind store -> postgres(host: "db", port: 5432)
  bind ranges -> redis(host: "queue", port: 6379)
  bind events -> redis(host: "queue", port: 6379)
  bind files -> s3(host: "s3", port: 9000)
  bind analytics -> clickhouse
  bind mail -> mailpit
  bind auth -> keycloak(host: "idp", import: "realm.json")
  bind uuid -> local
  bind LedgerApi -> endpoint(url: "http://service-ledger:3000")
  deploy docker
}

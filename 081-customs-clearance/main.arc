module customs_clearance @0.1.0 {
  meta {
    owner: "@genry"
    status: draft
    since: "2026-12-08"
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

// Customs clearance house: an import broker files a declaration, a Go
// classifier prices every line (HS chapter, duty rate, duty and VAT), a Python
// screener matches the importer and the goods against a denied-party list in
// S3 and writes evidence, and a Node job either asks the customs authority over
// HTTP or stops the entry for inspection. The authority is an external service
// with a mock; a 503 is retried by the queue, an accepted entry returns an
// entry number and lands in ClickHouse by chapter.
//
// External systems: PostgreSQL, Redis (queue + kv), MinIO/S3, ClickHouse,
// Keycloak, Mailpit and the customs authority mock. Three runtimes and four
// consumers (two Node, one Go, one Python).
//
// The declaration line goes through Go, the evidence through Python and the
// decision through Node, so no single runtime owns the whole flow.

type Declaration = {
  id: string,
  brokerId: string,
  brokerEmail: email,
  importer: string,
  originCountry: string,
  incoterm: string,
  currency: string,
  lines: int,
  valueCents: int,
  dutyCents: int,
  vatCents: int,
  riskScore: int,
  status: string,
  entryNumber: string,
  note: string,
  createdAt: datetime,
  updatedAt: datetime
}
type DeclarationAck = { id: string, status: string, lines: int }
type LineAck = {
  id: string,
  declarationId: string,
  hsCode: string,
  dutyRateBps: int,
  dutyCents: int
}
type DeclarationLine = {
  id: string,
  declarationId: string,
  sku: string,
  description: string,
  qty: int,
  unitValueCents: int,
  weightGrams: int,
  originCountry: string,
  hsCode: string,
  dutyRateBps: int,
  dutyCents: int,
  createdAt: datetime
}
type ScreenResult = {
  id: string,
  declarationId: string,
  subject: string,
  hits: int,
  riskScore: int,
  reason: string,
  createdAt: datetime
}
type DutyRow = { chapter: string, entries: int, dutyCents: int, vatCents: int }
type Stats = {
  declarations: int,
  cleared: int,
  inspection: int,
  rejected: int,
  dutyCents: int,
  vatCents: int
}
type Party = { name: string, aliases: list<string>, countries: list<string> }
type DutyEvent = {
  id: string,
  declarationId: string,
  importer: string,
  chapter: string,
  dutyCents: int,
  vatCents: int,
  at: datetime
}
type Failure = { id: string, step: string, error: string }

external service Customs : http {
  contract {
    op submit(input: {
      declarationId: string,
      importer: string,
      originCountry: string,
      valueCents: int,
      dutyCents: int,
      vatCents: int,
      lines: string
    }) -> { status: string, entryNumber: string, reason: string } {
      route: "POST /submit"
    }
  }
}

error Unauthorized
error Forbidden
error NotFound
error Invalid
error Conflict

service Api : http {
  uses store: sql
  uses cache: kv(ttl: 3600s)
  uses events: queue
  uses files: blob
  uses analytics: olap(orderBy: "at", ttl: 365d)
  uses mail: mail
  uses auth: identity
  uses uuid: ids

  effects {
    allow store.insert, store.fetch, store.find, store.update, store.updateWhere,
          store.count, store.aggregate,
          cache.counter,
          events.publish,
          files.put, files.get, files.getBytes,
          analytics.append, analytics.select,
          mail.send, auth.actor, uuid.new,
          Customs.submit
    deny net, fs, exec
  }

  contract {
    public op ping() -> { ok: bool } {
      route: "GET /v1/ping"
      status: 200
      errors: none
      post: result.ok
    }

    auth op createDeclaration(importer: string, originCountry: string, incoterm: string, currency: string) -> DeclarationAck {
      route: "POST /v1/declarations"
      status: 201
      effects: store.insert, auth.actor, uuid.new
      errors: Unauthorized, Invalid
      post: result.id != null
      on error Unauthorized: importer != null
      on error Invalid: importer != null
    }

    auth op addLine(declarationId: string, sku: string, description: string, qty: int, unitValueCents: int, weightGrams: int, originCountry: string) -> LineAck {
      route: "POST /v1/declarations/:declarationId/lines"
      status: 201
      effects: store.fetch, store.insert, store.updateWhere, auth.actor, uuid.new
      errors: Unauthorized, Forbidden, NotFound, Invalid, Conflict
      post: result.id != null
      on error Unauthorized: declarationId != null
      on error Forbidden: declarationId != null
      on error NotFound: declarationId != null
      on error Invalid: declarationId != null
      on error Conflict: declarationId != null
    }

    // The door only publishes: Go prices the lines, Python screens the party,
    // Node decides. The status is the observable trail of that chain.
    auth op submitDeclaration(declarationId: string) -> DeclarationAck {
      route: "POST /v1/declarations/:declarationId/submit"
      status: 202
      effects: store.fetch, store.find, store.update, events.publish, auth.actor
      errors: Unauthorized, Forbidden, NotFound, Invalid, Conflict
      post: result.id != null
      on error Unauthorized: declarationId != null
      on error Forbidden: declarationId != null
      on error NotFound: declarationId != null
      on error Invalid: declarationId != null
      on error Conflict: declarationId != null
    }

    auth op getDeclaration(declarationId: string) -> Declaration {
      route: "GET /v1/declarations/:declarationId"
      status: 200
      effects: store.fetch, auth.actor
      errors: Unauthorized, NotFound, Forbidden
      post: result.id != null
      on error Unauthorized: declarationId != null
      on error NotFound: declarationId != null
      on error Forbidden: declarationId != null
    }

    auth op listDeclarations() -> list<Declaration> {
      route: "GET /v1/declarations"
      status: 200
      effects: store.find, auth.actor
      errors: Unauthorized
      post: result != null
      on error Unauthorized: result != null
    }

    auth op getLines(declarationId: string) -> list<DeclarationLine> {
      route: "GET /v1/declarations/:declarationId/lines"
      status: 200
      effects: store.find, store.fetch, auth.actor
      errors: Unauthorized, NotFound, Forbidden
      post: result != null
      on error Unauthorized: declarationId != null
      on error NotFound: declarationId != null
      on error Forbidden: declarationId != null
    }

    auth op getScreen(declarationId: string) -> ScreenResult {
      route: "GET /v1/declarations/:declarationId/screen"
      status: 200
      effects: store.find, store.fetch, auth.actor
      errors: Unauthorized, NotFound, Forbidden
      post: result.id != null
      on error Unauthorized: declarationId != null
      on error NotFound: declarationId != null
      on error Forbidden: declarationId != null
    }

    // The evidence CSV Python wrote to S3 comes back as a file.
    auth op downloadEvidence(declarationId: string) -> bytes {
      route: "GET /v1/declarations/:declarationId/evidence"
      file: "text/csv", "evidence.csv"
      effects: store.fetch, files.getBytes, auth.actor
      errors: Unauthorized, NotFound, Forbidden, Conflict
      post: result != null
      on error Unauthorized: declarationId != null
      on error NotFound: declarationId != null
      on error Forbidden: declarationId != null
      on error Conflict: declarationId != null
    }

    // The denied-party list is a JSON document in S3. A list-of-records
    // parameter is allowed and does not create a table.
    auth op registerParties(parties: list<Party>) -> { ok: bool } {
      route: "POST /v1/parties"
      status: 201
      effects: files.put, auth.actor
      errors: Unauthorized, Invalid
      post: result.ok
      on error Unauthorized: parties != null
      on error Invalid: parties != null
    }

    auth op analytics() -> list<DutyRow> {
      route: "GET /v1/analytics"
      status: 200
      effects: analytics.select, auth.actor
      errors: Unauthorized
      post: result != null
      on error Unauthorized: result != null
    }

    auth op stats() -> Stats {
      route: "GET /v1/stats"
      status: 200
      effects: store.count, store.aggregate, auth.actor
      errors: Unauthorized
      post: result.declarations >= 0
      on error Unauthorized: result != null
    }

    // The Go classifier answered: totals are in, the snapshot goes to S3 and
    // Python is asked to screen the party before any authority call.
    job onPriced(declarationId: string, dutyCents: int, vatCents: int, lineCount: int, pricedAt: string) {
      on: events.lines_priced
      retry: 3
      effects: store.fetch, store.find, store.update, files.put, events.publish
      errors: none
    }

    // Python answered with the match. A high score stops the entry; otherwise
    // the external authority is asked and its answer decides the status.
    job decide(declarationId: string, hits: int, riskScore: int, reason: string, evidenceKey: string) {
      on: events.screening_done
      retry: 3
      effects: store.fetch, store.find, store.insert, store.update, cache.counter,
               analytics.append, mail.send, Customs.submit, uuid.new
      errors: none
    }

    // The saga's terminal state is a row, not only a log line.
    op recordFailure(step: string, error: string) -> Failure {
      route: "POST /v1/failures"
      status: 201
      effects: store.insert, uuid.new
      errors: Invalid
      post: result.id != null
      on error Invalid: step != null
    }
  }
}

// Go reads the line batch from the message, classifies every line and writes
// one row with the Go record verbs. No SQL query and no migration: the same
// table Node created.
service Classifier : http {
  language: go
  uses store: sql
  uses events: queue

  effects {
    allow store.update, events.publish
  }

  contract {
    public op ping() -> { ok: bool } {
      route: "GET /v1/ping"
      status: 200
      errors: none
      post: result.ok
    }

    job price(declarationId: string, linesJson: string, pricedAt: string) {
      on: events.declaration_submitted
      retry: 3
      effects: store.update, events.publish
      errors: none
    }
  }
}

// Python reads the denied-party list and the declaration snapshot from S3,
// matches by tokens, writes an evidence CSV and publishes the score. No table.
service Screener : http {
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

    job screen(declarationId: string, snapshotKey: string, partiesKey: string) {
      on: events.screening_requested
      retry: 3
      effects: files.get, files.put, events.publish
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
  bind Customs -> endpoint(url: "http://host.docker.internal:9098")
  deploy docker
}

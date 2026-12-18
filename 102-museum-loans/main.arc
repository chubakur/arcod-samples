module museum_loans @0.1.0 {
  meta {
    owner: "@genry"
    status: draft
    since: "2026-12-18"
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

// Museum loan registry: registrars catalog artworks and request loans for
// exhibitions. Node Api is the door and sole SQL writer: it validates the
// request, snapshots the artwork and loan to S3 and publishes loan_requested.
// Go Conservator reads the snapshots, re-checks availability, fragile travel
// limits and the crate climate corridor, claims the loan in Redis KV and
// publishes loan_assessed. Python Actuary asks the external Insurer service
// for the risk basis points, per-day rate and base premium, computes the
// premium and tax, writes the policy certificate CSV and LoanMetric in
// ClickHouse and publishes loan_decided. A Node job finalizes the loan:
// fences pending -> insured/rejected, records the InsurancePolicy row,
// increments the artwork counters and mails the borrower.
//
//   Api (Node)         HTTP door, SQL state, S3 snapshots, mail.
//   Conservator (Go)   consumer on loan_requested: artifact snapshot,
//                      availability, fragile limits, crate climate, KV claim.
//   Actuary (Py)       consumer on loan_assessed: Insurer quote, premium,
//                      policy CSV, OLAP metric.
//   Api job            finalizeLoan: fence, InsurancePolicy row, counters, mail.
//
// External systems: MySQL, Redis (cache + queue), MinIO/S3, Keycloak,
// Mailpit, ClickHouse and the Insurer HTTP mock. Seven. Three languages,
// two consumers.

error Unauthorized status 401
error Forbidden status 403
error NotFound status 404
error Invalid status 400
error Conflict status 409

type Artifact = {
  id: string,
  code: string,
  title: string,
  artist: string,
  valueCents: int,
  fragile: bool,
  requiresClimate: bool,
  minTempC: int,
  maxTempC: int,
  available: bool,
  loans: int,
  insuredCents: int,
  createdAt: datetime,
  updatedAt: datetime
}

type Loan = {
  id: string,
  number: string,
  borrowerEmail: email,
  borrowerName: string,
  artifactCode: string,
  destinationCity: string,
  distanceKm: int,
  days: int,
  crateTempC: int,
  state: string,
  reason: string,
  assessmentKey: string,
  policyKey: string,
  policyCsvKey: string,
  policyNo: string,
  coverageCents: int,
  premiumCents: int,
  taxCents: int,
  totalCents: int,
  decidedAt: string,
  createdAt: datetime,
  updatedAt: datetime
}

type LoanAck = {
  loanId: string,
  number: string,
  artifactCode: string,
  state: string
}

type InsurancePolicy = {
  id: string,
  loanId: string,
  number: string,
  borrowerEmail: email,
  artifactCode: string,
  destinationCity: string,
  days: int,
  distanceKm: int,
  coverageCents: int,
  premiumCents: int,
  taxCents: int,
  totalCents: int,
  policyNo: string,
  quoteNo: string,
  csvKey: string,
  createdAt: datetime
}

type LoanMetric = {
  id: string,
  loanId: string,
  artifactCode: string,
  destinationCity: string,
  days: int,
  distanceKm: int,
  coverageCents: int,
  premiumCents: int,
  taxCents: int,
  totalCents: int,
  state: string,
  recordedAt: datetime
}

type Board = {
  artifacts: int,
  availableArtifacts: int,
  loans: int,
  insured: int,
  rejected: int,
  policies: int,
  coverageCents: int,
  premiumCents: int,
  taxCents: int,
  totalCents: int,
  metrics: int,
  insuredMetrics: int
}

type QuoteRequest = {
  artifactCode: string,
  valueCents: int,
  destinationCity: string,
  days: int,
  distanceKm: int,
  fragile: bool
}

type QuoteReply = {
  riskBps: int,
  perDayCents: int,
  baseCents: int,
  quoteNo: string
}

external service Insurer : http {
  contract {
    op quote(request: QuoteRequest) -> QuoteReply {
      route: "POST /v1/quote"
    }
  }
}

service Api : http {
  uses store: sql
  uses events: queue
  uses files: blob
  uses analytics: olap(orderBy: "recordedAt", ttl: 365d)
  uses mail: mail
  uses auth: identity
  uses uuid: ids

  roles: registrar, admin

  effects {
    allow store.insert, store.fetch, store.find, store.update, store.updateWhere,
          store.count, store.aggregate,
          events.publish,
          files.put, files.get, files.getBytes,
          analytics.select,
          mail.send,
          auth.actor,
          uuid.new
    deny net, fs, exec
  }

  rules {
    unique Artifact.code
    unique Loan.number
    unique InsurancePolicy.loanId
  }

  contract {
    public op ping() -> { ok: bool } {
      route: "GET /v1/ping"
      status: 200
      errors: none
      post: result.ok
    }

    auth op registerArtifact(code: string, title: string, artist: string,
                             valueCents: int, fragile: bool,
                             requiresClimate: bool, minTempC: int,
                             maxTempC: int) -> Artifact {
      route: "POST /v1/artifacts"
      roles: admin
      status: 201
      effects: store.find, store.insert, files.put, auth.actor, uuid.new
      errors: Unauthorized, Forbidden, Invalid, Conflict
      post: result.id != null
      on error Unauthorized: code != null
      on error Forbidden: code != null
      on error Invalid: code != null
      on error Conflict: code != null
    }

    auth op artifacts() -> list<Artifact> {
      route: "GET /v1/artifacts"
      roles: registrar, admin
      status: 200
      effects: store.find, auth.actor
      errors: Unauthorized, Forbidden
      post: result != null
      on error Unauthorized: result != null
      on error Forbidden: result != null
    }

    auth op artifact(code: string) -> Artifact {
      route: "GET /v1/artifacts/:code"
      roles: registrar, admin
      status: 200
      effects: store.find, auth.actor
      errors: Unauthorized, Forbidden, NotFound
      post: result.id != null
      on error Unauthorized: code != null
      on error Forbidden: code != null
      on error NotFound: code != null
    }

    auth op retireArtifact(artifactId: string) -> Artifact {
      route: "POST /v1/artifacts/:artifactId/retire"
      roles: admin
      status: 200
      effects: store.fetch, store.update, files.put, auth.actor
      errors: Unauthorized, Forbidden, NotFound, Conflict
      post: result.available == false
      on error Unauthorized: artifactId != null
      on error Forbidden: artifactId != null
      on error NotFound: artifactId != null
      on error Conflict: artifactId != null
    }

    auth op requestLoan(number: string, borrowerEmail: string,
                        borrowerName: string, artifactCode: string,
                        destinationCity: string, distanceKm: int, days: int,
                        crateTempC: int) -> LoanAck {
      route: "POST /v1/loans"
      roles: registrar
      status: 201
      effects: store.find, store.insert, files.put, events.publish, auth.actor, uuid.new
      errors: Unauthorized, Forbidden, Invalid, Conflict
      post: result.loanId != null
      on error Unauthorized: number != null
      on error Forbidden: number != null
      on error Invalid: number != null
      on error Conflict: number != null
    }

    auth op loan(loanId: string) -> Loan {
      route: "GET /v1/loans/:loanId"
      roles: registrar, admin
      status: 200
      effects: store.fetch, auth.actor
      errors: Unauthorized, Forbidden, NotFound
      post: result.id != null
      on error Unauthorized: loanId != null
      on error Forbidden: loanId != null
      on error NotFound: loanId != null
    }

    auth op loanPolicyCsv(loanId: string) -> bytes {
      route: "GET /v1/loans/:loanId/policy.csv"
      roles: registrar, admin
      file: "text/csv", "policy.csv"
      effects: store.fetch, files.getBytes, auth.actor
      errors: Unauthorized, Forbidden, NotFound
      post: result != null
      on error Unauthorized: loanId != null
      on error Forbidden: loanId != null
      on error NotFound: loanId != null
    }

    auth op board() -> Board {
      route: "GET /v1/board"
      roles: admin
      status: 200
      effects: store.count, store.aggregate, analytics.select, auth.actor
      errors: Unauthorized, Forbidden
      post: result.loans >= 0
      on error Unauthorized: result != null
      on error Forbidden: result != null
    }

    // Actuary insured or rejected the loan; Node fences it, records the
    // InsurancePolicy row, updates the artwork counters and mails the borrower.
    job finalizeLoan(loanId: string, policyKey: string, state: string,
                     reason: string) {
      on: events.loan_decided
      retry: 3
      effects: store.fetch, store.find, store.insert, store.updateWhere,
              files.get, mail.send
      errors: none
    }
  }
}

// Reads the loan and artifact snapshots from S3, enforces availability,
// travel/duration limits for fragile objects and the crate climate corridor,
// claims the loan in Redis KV and writes assessments/<loanId>.json.
service Conservator : http {
  language: go
  uses events: queue
  uses files: blob
  uses cache: kv

  effects {
    allow cache.claim, cache.release, files.get, files.put, events.publish
  }

  contract {
    public op ping() -> { ok: bool } {
      route: "GET /v1/ping"
      status: 200
      errors: none
      post: result.ok
    }

    job assessLoan(loanId: string, loanKey: string, artifactCode: string) {
      on: events.loan_requested
      retry: 3
      effects: cache.claim, cache.release, files.get, files.put, events.publish
      errors: none
    }
  }
}

// Insures an assessed loan: asks the external Insurer for risk basis points,
// per-day rate and base premium, computes premium and tax, writes the policy
// certificate CSV and LoanMetric in ClickHouse, then publishes loan_decided.
service Actuary : http {
  language: python
  uses events: queue
  uses files: blob
  uses analytics: olap(orderBy: "recordedAt")

  effects {
    allow events.publish, files.get, files.put, analytics.append,
          Insurer.quote
  }

  contract {
    public op ping() -> { ok: bool } {
      route: "GET /v1/ping"
      status: 200
      errors: none
      post: result.ok
    }

    job insureLoan(loanId: string, assessmentKey: string) {
      on: events.loan_assessed
      retry: 3
      effects: events.publish, files.get, files.put, analytics.append,
               Insurer.quote
      errors: none
    }
  }
}

environment dev {
  bind store -> mysql(host: "db", port: 3306)
  bind cache -> redis(host: "queue", port: 6379)
  bind events -> redis(host: "queue", port: 6379)
  bind files -> s3(host: "s3", port: 9000)
  bind analytics -> clickhouse(host: "olap", port: 8123)
  bind mail -> mailpit
  bind auth -> keycloak(host: "idp", import: "realm.json")
  bind uuid -> local
  bind Insurer -> endpoint(url: "http://localhost:9098")
  deploy docker
}

module insuranceclaims @0.1.0 {
  meta {
    owner: "@genry"
    status: draft
    since: "2026-12-15"
  }
}

use capability arcod.std.sql @1
use capability arcod.std.queue @1
use capability arcod.std.blob @1
use capability arcod.std.mail @1
use capability arcod.std.identity @1
use capability arcod.std.olap @1
use capability arcod.std.ids @1

// An insurance claims platform (FNOL): a policyholder files a first notice of
// loss with photos in S3; Node freezes the claim, policy and prior-claims
// history into a snapshot. Go FraudGuard scores duplicate/velocity/amount
// indicators, Python Reserver computes coverage minus deductible and the
// payment schedule CSV, and Node finalises: external assessment, payout via
// the payment mock in installments, email to the holder and a loss metric in
// ClickHouse. High-risk claims stop in investigation without a payout.
//
//   Api (Node)       door and only SQL writer: policies, claims, payments;
//                    evidence bytes in S3; finalisation job.
//   Guard (Go)       consumer on claim_filed: rule/indicator scoring from S3.
//   Reserver (Python) consumer on claim_screened: reserve, installments, CSV.
//
// External systems: PostgreSQL, Redis (queue), MinIO/S3, Keycloak, Mailpit,
// ClickHouse and the assessor/payment mock. Seven.

error Unauthorized status 401
error Forbidden status 403
error NotFound status 404
error Invalid status 400
error Conflict status 409
error Unavailable status 503

type Policy = {
  id: string,
  policyNo: string,
  holderEmail: email,
  product: string,
  coverageLimitCents: int,
  deductibleCents: int,
  premiumCents: int,
  state: string,
  createdAt: datetime
}

type PolicyView = {
  id: string,
  policyNo: string,
  holderEmail: email,
  product: string,
  coverageLimitCents: int,
  deductibleCents: int,
  premiumCents: int,
  state: string,
  createdAt: datetime
}

type Claim = {
  id: string,
  policyId: string,
  policyNo: string,
  holderEmail: email,
  incidentDate: string,
  incidentType: string,
  description: string,
  amountCents: int,
  evidenceKeys: list<string>,
  evidenceCount: int,
  state: string,
  riskLevel: string,
  riskScore: int,
  riskFlags: string,
  reserveCents: int,
  payableCents: int,
  installments: int,
  paidCents: int,
  assessmentRef: string,
  paymentRef: string,
  createdAt: datetime,
  updatedAt: datetime
}

type ClaimView = {
  id: string,
  policyId: string,
  policyNo: string,
  holderEmail: email,
  incidentDate: string,
  incidentType: string,
  description: string,
  amountCents: int,
  evidenceCount: int,
  state: string,
  riskLevel: string,
  riskScore: int,
  riskFlags: string,
  reserveCents: int,
  payableCents: int,
  installments: int,
  paidCents: int,
  assessmentRef: string,
  paymentRef: string,
  createdAt: datetime,
  updatedAt: datetime
}

type EvidenceAck = {
  claimId: string,
  key: string,
  bytes: int,
  evidenceCount: int
}

type Payment = {
  id: string,
  claimId: string,
  installment: int,
  amountCents: int,
  reference: string,
  state: string,
  paidAt: datetime,
  createdAt: datetime
}

type LossMetric = {
  id: string,
  claimId: string,
  policyId: string,
  product: string,
  amountCents: int,
  reserveCents: int,
  payableCents: int,
  approved: bool,
  at: datetime
}

type Board = {
  policies: int,
  claims: int,
  payments: int,
  paidClaims: int,
  totalReserveCents: int,
  totalPaidCents: int,
  metrics: int
}

type AssessRequest = {
  claimId: string,
  policyNo: string,
  amountCents: int,
  reserveCents: int,
  riskLevel: string,
  evidenceCount: int
}

type AssessReply = {
  accepted: bool,
  approvedCents: int,
  reference: string,
  reason: string
}

type PayRequest = {
  claimId: string,
  installment: int,
  amountCents: int,
  reference: string
}

type PayReply = {
  paid: bool,
  reference: string,
  reason: string
}

external service Assessor : http {
  contract {
    op assess(request: AssessRequest) -> AssessReply {
      route: "POST /v1/assess"
    }
  }
}

external service Payments : http {
  contract {
    op pay(request: PayRequest) -> PayReply {
      route: "POST /v1/pay"
    }
  }
}

service Api : http {
  uses store: sql
  uses events: queue
  uses files: blob
  uses mail: mail
  uses auth: identity
  uses analytics: olap(orderBy: "at")
  uses uuid: ids

  roles: adjuster, policyholder, auditor

  effects {
    allow store.insert, store.fetch, store.find, store.update, store.count,
          store.aggregate,
          events.publish, files.get, files.getBytes, files.put, files.putBytes,
          mail.send, auth.actor, analytics.select, analytics.append, uuid.new,
          Assessor.assess, Payments.pay
    deny net, fs, exec
  }

  rules {
    unique Policy.policyNo
    unique Payment.(claimId, installment)
    index Claim.policyId
    index Payment.claimId
  }

  contract {
    public op ping() -> { ok: bool } {
      route: "GET /v1/ping"
      status: 200
      errors: none
      post: result.ok
    }

    auth op createPolicy(policyNo: string, holderEmail: email, product: string,
                         coverageLimitCents: int, deductibleCents: int,
                         premiumCents: int) -> PolicyView {
      route: "POST /v1/policies"
      roles: adjuster
      status: 201
      effects: store.insert, auth.actor, uuid.new
      errors: Unauthorized, Forbidden, Invalid, Conflict
      post: result.id != null
      on error Unauthorized: policyNo != null
      on error Forbidden: policyNo != null
      on error Invalid: policyNo != null
      on error Conflict: policyNo != null
    }

    auth op policy(policyId: string) -> PolicyView {
      route: "GET /v1/policies/:policyId"
      roles: adjuster, policyholder, auditor
      status: 200
      effects: store.fetch, auth.actor
      errors: Unauthorized, Forbidden, NotFound
      post: result.id != null
      on error Unauthorized: policyId != null
      on error Forbidden: policyId != null
      on error NotFound: policyId != null
    }

    // Draft FNOL. The holder uploads photos next and submits the draft; only
    // submit freezes the snapshot and starts the fraud guard.
    auth op createClaim(policyId: string, incidentDate: string,
                        incidentType: string, description: string,
                        amountCents: int) -> ClaimView {
      route: "POST /v1/policies/:policyId/claims"
      roles: policyholder
      status: 201
      effects: store.fetch, store.insert, auth.actor, uuid.new
      errors: Unauthorized, Forbidden, NotFound, Invalid, Conflict
      post: result.id != null
      on error Unauthorized: policyId != null
      on error Forbidden: policyId != null
      on error NotFound: policyId != null
      on error Invalid: policyId != null
      on error Conflict: policyId != null
    }

    auth op uploadEvidence(claimId: string, filename: string, contentType: string,
                           content: bytes(min: 1, max: 2mb)) -> EvidenceAck {
      route: "POST /v1/claims/:claimId/evidence"
      roles: policyholder
      status: 200
      effects: store.fetch, store.update, files.putBytes, auth.actor
      errors: Unauthorized, Forbidden, NotFound, Invalid, Conflict
      post: result.bytes > 0
      on error Unauthorized: claimId != null
      on error Forbidden: claimId != null
      on error NotFound: claimId != null
      on error Invalid: claimId != null
      on error Conflict: claimId != null
    }

    auth op submitClaim(claimId: string) -> ClaimView {
      route: "POST /v1/claims/:claimId/submit"
      roles: policyholder
      status: 200
      effects: store.fetch, store.find, store.update, files.put,
              events.publish, auth.actor
      errors: Unauthorized, Forbidden, NotFound, Invalid, Conflict
      post: result.state == "screening"
      on error Unauthorized: claimId != null
      on error Forbidden: claimId != null
      on error NotFound: claimId != null
      on error Invalid: claimId != null
      on error Conflict: claimId != null
    }

    auth op claim(claimId: string) -> ClaimView {
      route: "GET /v1/claims/:claimId"
      roles: policyholder, adjuster, auditor
      status: 200
      effects: store.fetch, auth.actor
      errors: Unauthorized, Forbidden, NotFound
      post: result.id != null
      on error Unauthorized: claimId != null
      on error Forbidden: claimId != null
      on error NotFound: claimId != null
    }

    auth op scheduleFile(claimId: string) -> bytes {
      route: "GET /v1/claims/:claimId/schedule.csv"
      roles: adjuster, auditor
      file: "text/csv", "schedule.csv"
      effects: store.fetch, files.getBytes, auth.actor
      errors: Unauthorized, Forbidden, NotFound
      post: result != null
      on error Unauthorized: claimId != null
      on error Forbidden: claimId != null
      on error NotFound: claimId != null
    }

    auth op board() -> Board {
      route: "GET /v1/board"
      roles: adjuster, auditor
      status: 200
      effects: store.count, store.aggregate, analytics.select, auth.actor
      errors: Unauthorized, Forbidden
      post: result.claims >= 0
      on error Unauthorized: result != null
      on error Forbidden: result != null
    }

    job finalizeClaim(claimId: string, reserveKey: string, csvKey: string,
                      riskLevel: string, reserveCents: int,
                      payableCents: int, installments: int) {
      on: events.claim_reserved
      retry: 3
      effects: store.fetch, store.find, store.insert, store.update,
              files.getBytes, mail.send, analytics.append, uuid.new,
              Assessor.assess, Payments.pay
      errors: none
    }
  }
}

// Go FraudGuard owns no table: it reads the frozen snapshot from S3, scores
// amount/claim history/incident/evidence indicators, writes screening json,
// publishes claim_screened.
service Guard : http {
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

    job screen(claimId: string, snapshotKey: string, requestedAt: string) {
      on: events.claim_filed
      retry: 3
      effects: events.publish, files.get, files.put
      errors: none
    }
  }
}

// Python Reserver owns no table: reads snapshot and screening, computes the
// reserve (coverage minus deductible, capped by amount), writes installments
// CSV + JSON and publishes claim_reserved.
service Reserver : http {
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

    job reserve(claimId: string, snapshotKey: string, screeningKey: string,
                riskLevel: string, flagCount: int) {
      on: events.claim_screened
      retry: 3
      effects: events.publish, files.get, files.put
      errors: none
    }
  }
}

environment dev {
  bind store -> postgres(host: "db", port: 5432)
  bind events -> redis(host: "queue", port: 6379)
  bind files -> s3(host: "s3", port: 9000)
  bind mail -> mailpit
  bind auth -> keycloak(host: "idp", import: "realm.json")
  bind analytics -> clickhouse(host: "olap", port: 8123)
  bind uuid -> local
  bind Assessor -> endpoint(url: "http://services:9096")
  bind Payments -> endpoint(url: "http://services:9096")
  deploy docker
}

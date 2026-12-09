module municipal_permits @0.1.0 {
  meta {
    owner: "@genry"
    status: draft
    since: "2026-12-09"
  }
}

use capability arcod.std.sql @1
use capability arcod.std.kv @1
use capability arcod.std.queue @1
use capability arcod.std.blob @1
use capability arcod.std.mail @1
use capability arcod.std.identity @1
use capability arcod.std.ids @1

// Municipal permit desk: a resident files a building, event or sign permit,
// the fee desk prices it and opens an invoice at the city payment gateway,
// a site inspector checks the evidence, and a permit number is issued into a
// public registry. Three runtimes share the work and none of them owns the
// whole flow.
//
//   Api (Node)        the door and the SQL owner: applications, evidence
//                     uploads, payment capture, the public registry, mail.
//   FeeDesk (Python)  a consumer on application_submitted: reads the snapshot
//                     from S3, prices the permit, opens the invoice at the
//                     gateway (a non-front runtime calling an external service)
//                     and writes the fee notice back to S3.
//   Inspector (Go)    a consumer on permit_paid: reads every evidence object
//                     byte-for-byte, checks the image magic and the zoning
//                     checklist, writes the inspection report to S3.
//
// External systems: PostgreSQL, Redis (queue + kv), MinIO/S3, Keycloak,
// Mailpit and the CityPay mock. Five jobs, two of them in another runtime.

type Application = {
  id: string,
  applicantId: string,
  applicantEmail: email,
  kind: string,
  zone: string,
  areaSqm: int,
  address: string,
  description: string,
  status: string,
  feeCents: int,
  paidCents: int,
  invoiceRef: string,
  permitNumber: string,
  snapshotKey: string,
  reportKey: string,
  evidenceCount: int,
  evidenceKeys: list<string>,
  inspectionState: string,
  verdict: string,
  findings: string,
  reminderSent: int,
  createdAt: datetime,
  updatedAt: datetime
}

type Payment = {
  id: string,
  applicationId: string,
  reference: string,
  amountCents: int,
  status: string,
  receipt: string,
  paidAt: datetime,
  createdAt: datetime
}

type RegistryEntry = {
  permitNumber: string,
  kind: string,
  zone: string,
  address: string,
  areaSqm: int,
  approvedAt: datetime
}

type RegistryPage = { items: list<RegistryEntry>, total: int }
type ApplyAck = { id: string, status: string, snapshotKey: string }
type EvidenceAck = { applicationId: string, key: string, bytes: int, evidenceCount: int }
type PayAck = { id: string, status: string, paidCents: int, receipt: string }
type Stats = {
  applications: int,
  approved: int,
  rejected: int,
  awaitingPayment: int,
  collectedCents: int
}

// The city payment gateway. An invoice is opened by the fee desk (Python) and
// charged by the door (Node); both are non-Node paths for one of them.
external service CityPay : http {
  contract {
    op invoice(applicationId: string, amountCents: int, memo: string) -> {
      reference: string, status: string, amountCents: int
    } {
      route: "POST /invoices"
    }
    op charge(reference: string, amountCents: int) -> {
      status: string, receipt: string, amountCents: int
    } {
      route: "POST /charges"
    }
  }
}

error Unauthorized
error Forbidden
error NotFound
error Invalid
error Conflict
error Unavailable

service Api : http {
  uses store: sql
  uses events: queue
  uses files: blob
  uses mail: mail
  uses auth: identity
  uses uuid: ids

  effects {
    allow store.insert, store.fetch, store.find, store.update, store.count,
          events.publish, events.publishLater,
          files.put, files.putBytes,
          mail.send, auth.actor, uuid.new,
          CityPay.charge
    deny net, fs, exec
  }

  rules {
    unique Payment.reference
    index Application.status
  }

  contract {
    public op ping() -> { ok: bool } {
      route: "GET /v1/ping"
      status: 200
      errors: none
      post: result.ok
    }

    // A resident files an application. The row is written here, the snapshot
    // goes to S3 for the fee desk, and the fee is not computed in this process.
    auth op apply(kind: string, zone: string, areaSqm: int, address: string, description: string) -> ApplyAck {
      route: "POST /v1/applications"
      status: 201
      effects: store.find, store.insert, files.put,
               events.publish, events.publishLater, mail.send, auth.actor, uuid.new
      errors: Unauthorized, Conflict, Invalid
      post: result.id != null
      on error Unauthorized: kind != null
      on error Conflict: address != null
      on error Invalid: kind != null
    }

    // Evidence is a base64 JSON string because a bytes parameter is text; the
    // body decodes it and stores the object byte-for-byte.
    auth op uploadEvidence(applicationId: string, filename: string, contentType: string, content: bytes(min: 1, max: 2mb)) -> EvidenceAck {
      route: "POST /v1/applications/:applicationId/evidence"
      status: 201
      effects: store.fetch, store.update, files.put, files.putBytes, auth.actor
      errors: Unauthorized, NotFound, Forbidden, Invalid
      post: result.bytes > 0
      on error Unauthorized: applicationId != null
      on error NotFound: applicationId != null
      on error Forbidden: applicationId != null
      on error Invalid: applicationId != null
    }

    auth op application(applicationId: string) -> Application {
      route: "GET /v1/applications/:applicationId"
      status: 200
      effects: store.fetch, auth.actor
      errors: Unauthorized, NotFound, Forbidden
      post: result.id != null
      on error Unauthorized: applicationId != null
      on error NotFound: applicationId != null
      on error Forbidden: applicationId != null
    }

    // Payment is captured at the gateway synchronously, then the inspection
    // chain starts. A repeated call is refused by the row status, not by luck.
    auth op pay(applicationId: string) -> PayAck {
      route: "POST /v1/applications/:applicationId/pay"
      status: 200
      effects: store.fetch, store.insert, store.update, auth.actor, uuid.new,
               events.publish, CityPay.charge
      errors: Unauthorized, NotFound, Forbidden, Conflict, Invalid, Unavailable
      post: result.status != null
      on error Unauthorized: applicationId != null
      on error NotFound: applicationId != null
      on error Forbidden: applicationId != null
      on error Conflict: applicationId != null
      on error Invalid: applicationId != null
      on error Unavailable: applicationId != null
    }

    // The registry is public: no token, no owner filter, no PII beyond the
    // address the permit itself publishes.
    public op registry(zone: string) -> RegistryPage {
      route: "GET /v1/registry"
      status: 200
      effects: store.find, store.count
      errors: none
      post: result.total >= 0
    }

    public op registryEntry(permitNumber: string) -> RegistryEntry {
      route: "GET /v1/registry/:permitNumber"
      status: 200
      effects: store.find
      errors: NotFound
      post: result.permitNumber != null
      on error NotFound: permitNumber != null
    }

    // Staff only: the actor carries realm roles, so a clerk is a token fact,
    // not a field the caller can set.
    auth op stats() -> Stats {
      route: "GET /v1/stats"
      status: 200
      effects: store.count, store.find, auth.actor
      errors: Unauthorized, Forbidden
      post: result.applications >= 0
      on error Unauthorized: result != null
      on error Forbidden: result != null
    }

    job recordFee(applicationId: string, amountCents: int, reference: string, noticeKey: string) {
      on: events.fee_assessed
      retry: 3
      effects: store.fetch, store.update, mail.send
      errors: none
    }

    job remind(applicationId: string) {
      on: events.permit_reminder
      retry: 2
      effects: store.fetch, store.update, mail.send
      errors: none
    }

    job decidePermit(applicationId: string, verdict: string, score: int, findings: string, reportKey: string, evidenceCount: int) {
      on: events.inspection_done
      retry: 3
      effects: store.fetch, store.find, store.update, mail.send
      errors: none
    }
  }
}

// Python owns the price list. It reads the snapshot Node wrote, calls the
// gateway (the endpoint URL now reaches a consumer, #131) and hands the fee
// back in an event. A 503 from the gateway is raised, so the job retries.
service FeeDesk : http {
  language: python
  uses events: queue
  uses files: blob

  effects {
    allow files.get, files.put, events.publish, CityPay.invoice
  }

  contract {
    public op ping() -> { ok: bool } {
      route: "GET /v1/ping"
      status: 200
      errors: none
      post: result.ok
    }

    job assess(applicationId: string, snapshotKey: string) {
      on: events.application_submitted
      retry: 3
      effects: files.get, files.put, events.publish, CityPay.invoice
      errors: none
    }
  }
}

// Go owns the site check. Every evidence object is read as bytes, the image
// magic is checked, and the zoning checklist is applied before the report is
// written. It writes no SQL: the row belongs to the door.
service Inspector : http {
  language: go
  uses events: queue
  uses files: blob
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

    job inspect(applicationId: string, kind: string, zone: string, areaSqm: int, evidenceKeys: list<string>) {
      on: events.permit_paid
      retry: 3
      effects: files.get, files.put, events.publish, cache.counter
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
  bind uuid -> local
  bind CityPay -> endpoint(url: "http://host.docker.internal:9099")
  deploy docker
}

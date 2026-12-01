module tax_invoice_clearing @0.1.0 {
  meta {
    owner: "@genry"
    status: "draft"
    since: "2026-12-01"
  }
}

use capability arcod.std.sql @1
use capability arcod.std.queue @1
use capability arcod.std.blob @1
use capability arcod.std.mail @1
use capability arcod.std.identity @1
use capability arcod.std.ids @1

// A tax invoice clearing house. Companies upload a batch of invoices as one
// JSON object; the edge stores the object in S3 and asks the Go validator to
// read it back and check every line and the declared totals. An accepted batch
// gets a receipt from the tax authority in S3 and two background events: a Go
// archive consumer writes the object fingerprint to Redis, and a Python
// consumer keeps the accepted-batch audit counters.
//
// Three runtimes, three queue topics, one object store:
//   Node edge   -> S3 + Postgres + Redis + Keycloak + Mailpit + tax authority
//   Go validator-> S3 read, HTTP verdict; archive consumer writes Redis
//   Python desk -> VAT rate table, accepted counters in Redis

type Company = {
  id: string,
  ownerId: string,
  name: string,
  taxId: string,
  email: email,
  country: string,
  vatRateBps: int,
  currency: string,
  createdAt: datetime
}

// phase: validating | accepted | rejected.
type Batch = {
  id: string,
  companyId: string,
  ownerId: string,
  companyEmail: email,
  taxId: string,
  country: string,
  currency: string,
  invoiceCount: int,
  netCents: int,
  vatCents: int,
  grossCents: int,
  phase: string,
  objectKey: string,
  receiptKey: string?,
  authorityRef: string?,
  failReason: string?,
  createdAt: datetime,
  updatedAt: datetime,
  notifiedAt: datetime?
}

type Invoice = {
  id: string,
  batchId: string,
  number: string,
  netCents: int,
  vatCents: int,
  grossCents: int
}

type TaxRate = {
  country: string,
  rateBps: int
}

type AuditTotals = {
  batches: int,
  vatCents: int
}

type BatchStats = {
  batches: int,
  accepted: int,
  rejected: int,
  invoices: int,
  netCents: int,
  vatCents: int,
  auditBatches: int,
  auditVatCents: int
}

type AuthorityReceipt = {
  ref: string,
  accepted: bool,
  message: string
}

type Verdict = {
  valid: bool,
  reason: string,
  invoices: int,
  netCents: int,
  vatCents: int,
  grossCents: int
}

type Fingerprint = {
  key: string?
}

error Unauthorized
error Invalid
error NotFound
error Forbidden
error Conflict
error Unavailable

// The tax authority gateway. It is idempotent by batch id: a retried submit
// returns the same registration reference.
external service TaxApi : http {
  contract {
    op submit(batchId: string, taxId: string, amountCents: int) -> AuthorityReceipt {
      route: "POST /tax/submit"
    }
  }
}

// The Go validator. The edge sends the object key and the declared totals; the
// validator reads the bytes from S3 itself and returns the verdict.
external service ValidatorApi : http {
  contract {
    op validate(batchId: string, objectKey: string, rateBps: int, invoiceCount: int, netCents: int, vatCents: int, grossCents: int) -> Verdict {
      route: "POST /v1/validator/validate"
    }
  }
}

// The Python rate desk and audit counter. The rate table lives there, not in
// the edge, so a new country is one Python change.
external service TaxDeskApi : http {
  contract {
    op rate(country: string) -> TaxRate {
      route: "GET /v1/rates/:country"
    }
    op audit() -> AuditTotals {
      route: "GET /v1/audit"
    }
  }
}

service Api : http {
  uses store: sql
  uses events: queue
  uses files: blob
  uses mail: mail
  uses auth: identity
  uses uuid: ids
  uses verdicts: kv

  roles: admin

  effects {
    allow store.insert, store.fetch, store.find, store.update,
          store.count, store.aggregate,
          events.publish, events.dead,
          files.putBytes, files.getBytes,
          mail.send, auth.actor, uuid.new,
          verdicts.get,
          ValidatorApi.validate,
          TaxDeskApi.rate, TaxDeskApi.audit, TaxApi.submit
    deny net, fs, exec
  }

  rules {
    unique Company.taxId
  }

  contract {
    auth op createCompany(name: string, taxId: string, email: email, country: string, currency: string?) -> Company {
      route: "POST /v1/companies"
      effects: store.insert, auth.actor, uuid.new, TaxDeskApi.rate
      errors: Unauthorized, Invalid, Conflict, Unavailable
      post: result.id != null
      on error Unauthorized: taxId != null
      on error Invalid: country != null
      on error Conflict: taxId != null
      on error Unavailable: taxId != null
    }

    auth op myCompanies() -> list<Company> {
      route: "GET /v1/companies"
      effects: store.find, auth.actor
      errors: Unauthorized
      post: result != null
      on error Unauthorized: result != null
    }

    // The client uploads one JSON array as a string: [{number, netCents}].
    // The edge computes VAT per line from the Python rate table, stores the
    // bytes in S3 and publishes the batch. Validation is asynchronous.
    auth op createBatch(companyId: string, invoicesJson: string) -> Batch {
      route: "POST /v1/batches"
      effects: store.fetch, store.insert, files.putBytes, events.publish,
              auth.actor, uuid.new, TaxDeskApi.rate
      errors: Unauthorized, Invalid, NotFound, Forbidden, Conflict
      post: result.id != null
      on error Unauthorized: companyId != null
      on error Invalid: invoicesJson != null
      on error NotFound: companyId != null
      on error Forbidden: companyId != null
      on error Conflict: companyId != null
    }

    auth op myBatches() -> list<Batch> {
      route: "GET /v1/batches"
      effects: store.find, auth.actor
      errors: Unauthorized
      post: result != null
      on error Unauthorized: result != null
    }

    auth op batch(batchId: string) -> Batch {
      route: "GET /v1/batches/:batchId"
      effects: store.fetch, auth.actor
      errors: Unauthorized, NotFound, Forbidden
      post: result.id != null
      on error Unauthorized: batchId != null
      on error NotFound: batchId != null
      on error Forbidden: batchId != null
    }

    // The receipt is the exact text object from S3, not a JSON wrapper.
    auth op receipt(batchId: string) -> bytes {
      route: "GET /v1/batches/:batchId/receipt"
      file: "text/plain", "receipt.txt"
      effects: store.fetch, files.getBytes, auth.actor
      errors: Unauthorized, NotFound, Forbidden, Conflict
      post: result != null
      on error Unauthorized: batchId != null
      on error NotFound: batchId != null
      on error Forbidden: batchId != null
      on error Conflict: batchId != null
    }

    auth op stats() -> BatchStats {
      route: "GET /v1/stats"
      roles: admin
      effects: store.count, store.aggregate, auth.actor, TaxDeskApi.audit
      errors: Unauthorized, Forbidden
      post: result.batches >= 0
      on error Unauthorized: result != null
      on error Forbidden: result != null
    }

    public op dead() -> list<string> {
      route: "GET /v1/dead"
      effects: events.dead
      errors: none
      post: result != null
    }

    // The Go archive consumer writes the object key to Redis after a batch is
    // accepted. A read op is enough to observe it; the write is asynchronous.
    auth op fingerprint(batchId: string) -> Fingerprint {
      route: "GET /v1/batches/:batchId/fingerprint"
      effects: store.fetch, auth.actor, verdicts.get
      errors: Unauthorized, NotFound, Forbidden
      post: result.key != null
      on error Unauthorized: batchId != null
      on error NotFound: batchId != null
      on error Forbidden: batchId != null
    }
  }
}

// Go validator: reads the batch object from S3 and re-computes every line.
// The HTTP validate op is called by the edge; the archive job is a background
// consumer that records the object key in Redis once the batch is accepted.
service Validator : http {
  language: go
  uses files: blob
  uses events: queue
  uses verdicts: kv

  effects {
    allow files.get, verdicts.set
  }

  contract {
    public op ping() -> { ok: bool } {
      route: "GET /v1/validator/ping"
      errors: none
      post: result.ok
    }

    public op validate(batchId: string, objectKey: string, rateBps: int, invoiceCount: int, netCents: int, vatCents: int, grossCents: int) -> Verdict {
      route: "POST /v1/validator/validate"
      status: 200
      errors: none
      post: result.reason != null
    }

    job archive(batchId: string, objectKey: string) {
      on: events.fingerprints
      retry: 3
      effects: verdicts.set
      errors: none
    }
  }
}

// Python tax desk: the country rate table and the accepted-batch audit
// counters. It owns no SQL and no S3, but it does own a queue consumer.
service TaxDesk : http {
  language: python
  uses calcs: kv
  uses events: queue

  effects {
    allow calcs.get, calcs.set
  }

  contract {
    public op rate(country: string) -> TaxRate {
      route: "GET /v1/rates/:country"
      errors: Invalid
      post: result.rateBps >= 0
      on error Invalid: country != null
    }

    public op audit() -> AuditTotals {
      route: "GET /v1/audit"
      errors: none
      post: result.batches >= 0
    }

    job auditAccepted(batchId: string, vatCents: int) {
      on: events.accepted
      retry: 3
      effects: calcs.get, calcs.set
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
  bind uuid -> local
  bind verdicts -> redis(host: "queue", port: 6379)
  bind calcs -> redis(host: "queue", port: 6379)
  bind ValidatorApi -> endpoint(url: "http://service-validator:3000")
  bind TaxApi -> endpoint(url: "http://localhost:8099")
  bind TaxDeskApi -> endpoint(url: "http://service-tax-desk:3000")
  deploy docker
}

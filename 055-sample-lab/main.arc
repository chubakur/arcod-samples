module sample_lab @0.1.0 {
  meta {
    owner: "@genry"
    status: "draft"
    since: "2026-11-30"
  }
}

use capability arcod.std.sql @1
use capability arcod.std.queue @1
use capability arcod.std.blob @1
use capability arcod.std.kv @1
use capability arcod.std.mail @1
use capability arcod.std.ids @1

type SampleId = uuid
type Money = int

// The lab order. clientRef is the clinic's idempotency key. status walks
// registered -> analyzed; flag is written by the Node consumer from the Go
// worker's answer. invoiceId points into the kv record the Python service
// owns, so no cross-language row is ever rewritten.
type Sample = {
  id: SampleId,
  clientRef: string,
  patientRef: string,
  patientEmail: string,
  testCode: string,
  value: float,
  priority: string,
  plan: string,
  status: string,
  flag: string,
  invoiceId: string,
  createdAt: datetime,
  analyzedAt: datetime?
}

// Written by the Go analyzer into redis. refLow/refHigh travel with the
// result so the Node report never re-implements the reference table.
type Analysis = {
  sampleId: string,
  flag: string,
  value: float,
  refLow: float,
  refHigh: float,
  at: string
}

// Owned by the Python billing service, also in redis. Amounts are integer
// cents; the plan decides the coverage share.
type Invoice = {
  id: string,
  sampleId: string,
  testCode: string,
  amountCents: Money,
  coverageCents: Money,
  patientCents: Money,
  plan: string,
  status: string,
  createdAt: string
}

type SampleView = {
  sample: Sample,
  analysis: Analysis?,
  invoice: Invoice?
}

type SampleList = {
  items: list<Sample>,
  next: string?
}

type Ack = {
  ok: bool,
  skipped: bool
}

error Invalid
error NotFound
error Conflict

// The Python invoice service, reached by the Node consumer. It runs in the
// same module but in another runtime and owns its own redis records, so the
// contract is the only shared surface.
external service BillingApi : http {
  contract {
    op quote(sampleId: string, testCode: string, plan: string) -> Invoice {
      route: "POST /v1/billing/quote"
    }
  }
}

// The public edge: Postgres for orders, redis for the queue and the live
// cross-language records, S3 for the report bytes, mailpit for the letter.
service Api : http {
  uses store: sql(ttl: 31536000s)
  uses live: kv(ttl: 86400s)
  uses events: queue
  uses files: blob
  uses mail: mail
  uses uuid: ids

  effects {
    allow store.insert, store.fetch, store.find, store.update,
          live.get,
          events.publish,
          files.putBytes, files.getBytes,
          mail.send, uuid.new, BillingApi.quote
  }

  rules {
    unique Sample.clientRef
    index Sample.status
  }

  contract {
    // Accepted once per clinic reference: 201 the first time, 200 with the
    // same row after that. Registering publishes "sample" for the Go worker.
    public op createSample(clientRef: string, patientRef: string, patientEmail: string, testCode: string, value: float, priority: string, plan: string) -> Sample {
      route: "POST /v1/samples"
      status: created 201, existed 200
      effects: store.find, store.insert, events.publish, uuid.new
      errors: Invalid, Conflict
      post: result.id != null
      on error Invalid: clientRef != null
      on error Conflict: clientRef != null
    }

    // The row plus the two records other languages wrote. Absent analysis or
    // invoice stays null; the edge never invents a result.
    public op getSample(id: SampleId) -> SampleView {
      route: "GET /v1/samples/:id"
      effects: store.fetch, live.get
      errors: NotFound
      post: result.sample.id != null
      on error NotFound: id != null
    }

    // A real byte download from object storage, written by onResult.
    public op report(id: SampleId) -> bytes {
      route: "GET /v1/samples/:id/report"
      file: "text/plain", "report.txt"
      effects: store.fetch, files.getBytes
      errors: NotFound
      post: result != null
      on error NotFound: id != null
    }

    // Keyset page over the rows; the filter is optional.
    public op listSamples(status: string?) -> SampleList {
      route: "GET /v1/samples"
      effects: store.find
      post: result.items != null
    }

    // Consumes the Go worker's "result" message: status, report bytes, then a
    // call into the Python invoice service. A retry is safe because status is
    // checked before any write.
    job onResult(sampleId: string, flag: string) {
      on: events.result
      retry: 2
      effects: store.fetch, store.update, live.get, files.putBytes, BillingApi.quote
      errors: none
    }

    // Consumes the Python service's "invoice" message and mails the patient.
    // The totals travel in the payload, so the letter needs no second read.
    job onInvoice(sampleId: string, amountCents: int, coverageCents: int, patientCents: int) {
      on: events.invoice
      retry: 1
      effects: store.fetch, mail.send
      errors: none
    }
  }
}

// Go worker. The kit has kv and queue only, which is exactly what this step
// needs: read the sample event, compare the value with the reference range,
// keep the analysis in redis and publish the result for the Node consumer.
service Analyzer : http {
  language: go
  uses live: kv(ttl: 86400s)
  uses events: queue

  effects {
    allow live.set, events.publish
  }

  contract {
    public op ping() -> { ok: bool } {
      route: "GET /v1/analyzer/ping"
      post: result.ok
    }

    job analyze(sampleId: string, testCode: string, value: float) {
      on: events.sample
      retry: 2
      effects: live.set, events.publish
      errors: none
    }
  }
}

// Python worker. It prices the test, applies the plan's coverage, stores the
// invoice in redis under the sample id and publishes "invoice" for the Node
// consumer. The body is stdlib only; the image installs nothing.
service Billing : http {
  language: python
  uses live: kv(ttl: 86400s)
  uses events: queue
  uses uuid: ids

  effects {
    allow live.get, live.set, events.publish, uuid.new
  }

  contract {
    // A repeat for the same sample returns the stored invoice, so a retried
    // Node job does not bill twice. A plain action, hence 200.
    public op quote(sampleId: string, testCode: string, plan: string) -> Invoice {
      route: "POST /v1/billing/quote"
      status: 200
      effects: live.get, live.set, events.publish, uuid.new
      errors: Invalid
      post: result.id != null
      on error Invalid: testCode != null
    }
  }
}

environment dev {
  bind store -> postgres(host: "db", port: 5432)
  bind live -> redis(host: "kv", port: 6379)
  bind events -> redis(host: "kv", port: 6379)
  bind files -> s3(host: "s3", port: 9000)
  bind mail -> mailpit
  bind uuid -> local
  bind BillingApi -> endpoint(url: "http://service-billing:3000")
  deploy docker
}

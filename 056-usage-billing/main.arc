module usage_billing @0.1.0 {
  meta {
    owner: "@genry"
    status: "draft"
    since: "2026-11-30"
  }
}

use capability arcod.std.sql @1
use capability arcod.std.queue @1
use capability arcod.std.blob @1
use capability arcod.std.olap @1
use capability arcod.std.mail @1
use capability arcod.std.ids @1

type AccountId = uuid
type Money = int

// A customer of the metering API. The slug is the public handle and the
// unique key; plan decides the included volume and the per-unit price.
type Account = {
  id: AccountId,
  slug: string,
  name: string,
  email: string,
  plan: string,
  status: string,
  createdAt: datetime
}

// The Postgres inbox row: one per client event id, written before the queue
// message. It is the dedup key and the progress marker for the consumer.
type UsageRecord = {
  id: string,
  eventId: string,
  accountId: string,
  metric: string,
  quantity: int,
  at: datetime,
  status: string,
  createdAt: datetime
}

// The append-only analytical row in ClickHouse. The consumer writes one per
// accepted inbox row; a retried append may duplicate it, so the close reads
// only rows of an inbox that is already marked stored.
type UsageEvent = {
  id: string,
  accountId: string,
  metric: string,
  quantity: int,
  at: datetime
}

type MetricTotal = {
  metric: string,
  quantity: int
}

type UsageSummary = {
  accountId: string,
  from: datetime,
  to: datetime,
  totals: list<MetricTotal>
}

// One close request for one calendar month. The unique (accountId, period)
// makes a repeated close a 200, not a second invoice.
type Period = {
  id: string,
  accountId: string,
  period: string,
  from: datetime,
  to: datetime,
  status: string,
  invoiceId: string,
  createdAt: datetime
}

// The Go rater's answer: three line totals and their sum, integer cents.
type Quote = {
  apiCents: int,
  storageCents: int,
  egressCents: int,
  subtotalCents: int
}

// The Python document service's answer: the printable body plus the tax it
// calculated. The Node consumer stores both without re-implementing tax.
type Rendered = {
  body: string,
  taxCents: int,
  totalCents: int
}

type Invoice = {
  id: string,
  accountId: string,
  periodId: string,
  period: string,
  apiCalls: int,
  storageGb: int,
  egressGb: int,
  apiCents: int,
  storageCents: int,
  egressCents: int,
  subtotalCents: int,
  taxCents: int,
  totalCents: int,
  status: string,
  key: string,
  paymentRef: string,
  mailedAt: datetime?,
  createdAt: datetime,
  paidAt: datetime?
}

type PaymentResult = {
  ref: string
}

error Invalid
error NotFound
error Conflict

// The Go pricing engine: tiered charges for the three metered products. It
// owns the tables, so the Node edge never duplicates a price list.
external service RaterApi : http {
  contract {
    op rate(plan: string, apiCalls: int, storageGb: int, egressGb: int) -> Quote {
      route: "POST /v1/rate"
    }
  }
}

// The Python document service: tax and the printable invoice body.
external service DocumentApi : http {
  contract {
    op render(invoiceId: string, accountName: string, period: string, apiCalls: int, storageGb: int, egressGb: int, apiCents: int, storageCents: int, egressCents: int, subtotalCents: int) -> Rendered {
      route: "POST /v1/render"
    }
  }
}

// The external payment processor. The smoke run starts a mock on the host; a
// 503 on the first attempt is retried by the charge consumer.
external service Payments : http {
  contract {
    op charge(invoiceId: string, amountCents: int, currency: string) -> PaymentResult {
      route: "POST /v1/charge"
    }
  }
}

// The edge and the three consumers. It owns Postgres, the Redis queue, S3
// invoice bytes, ClickHouse usage rows and Mailpit letters.
service Api : http {
  uses store: sql(ttl: 31536000s)
  uses tasks: queue
  uses files: blob
  uses analytics: olap(orderBy: "at", ttl: 365d)
  uses mail: mail
  uses uuid: ids

  effects {
    allow store.insert, store.fetch, store.find, store.update,
          tasks.publish,
          files.putBytes, files.getBytes,
          analytics.append, analytics.select,
          mail.send, uuid.new,
          RaterApi.rate, DocumentApi.render, Payments.charge
  }

  rules {
    unique Account.slug
    unique UsageRecord.eventId
    unique Period.(accountId, period)
    unique Invoice.periodId
    index UsageRecord.accountId
    index Invoice.accountId
  }

  contract {
    // A repeated slug is 409: the account id is the identity every later
    // write hangs off, so a silent second row would split the tenant.
    public op createAccount(slug: string, name: string, email: string, plan: string) -> Account {
      route: "POST /v1/accounts"
      effects: store.find, store.insert, uuid.new
      errors: Invalid, Conflict
      post: result.id != null
      on error Invalid: slug != null
      on error Conflict: slug != null
    }

    public op getAccount(id: AccountId) -> Account {
      route: "GET /v1/accounts/:id"
      effects: store.fetch
      errors: NotFound
      post: result.id != null
      on error NotFound: id != null
    }

    // Accept once per client event id: 201 the first time, 200 with the same
    // inbox row after that. The queue message carries only the row id.
    public op recordUsage(eventId: string, accountId: string, metric: string, quantity: int, at: datetime) -> UsageRecord {
      route: "POST /v1/usage"
      status: created 201, existed 200
      effects: store.fetch, store.find, store.insert, tasks.publish, uuid.new
      errors: Invalid, NotFound, Conflict
      post: result.id != null
      on error Invalid: eventId != null
      on error NotFound: accountId != null
      on error Conflict: eventId != null
    }

    // The typed OLAP read: sums by metric for one account and window.
    public op usageSummary(accountId: AccountId, from: datetime?, to: datetime?) -> UsageSummary {
      route: "GET /v1/accounts/:accountId/usage"
      effects: store.fetch, analytics.select
      errors: NotFound
      post: result.accountId != null
      on error NotFound: accountId != null
    }

    // Queue the month close; the consumer does the OLAP read, the two
    // cross-language calls and the writes. A repeat answers 200 with the
    // existing period instead of a second invoice.
    public op closePeriod(accountId: AccountId, period: string) -> Period {
      route: "POST /v1/accounts/:accountId/periods"
      status: created 201, existed 200
      effects: store.fetch, store.find, store.insert, tasks.publish, uuid.new
      errors: Invalid, NotFound, Conflict
      post: result.id != null
      on error Invalid: period != null
      on error NotFound: accountId != null
      on error Conflict: accountId != null
    }

    public op getPeriod(id: string) -> Period {
      route: "GET /v1/periods/:id"
      effects: store.fetch
      errors: NotFound
      post: result.id != null
      on error NotFound: id != null
    }

    public op getInvoice(id: string) -> Invoice {
      route: "GET /v1/invoices/:id"
      effects: store.fetch
      errors: NotFound
      post: result.id != null
      on error NotFound: id != null
    }

    // The printable invoice is a real byte download written by settlePeriod.
    public op invoiceFile(id: string) -> bytes {
      route: "GET /v1/invoices/:id/file"
      file: "text/plain", "invoice.txt"
      effects: store.fetch, files.getBytes
      errors: NotFound
      post: result != null
      on error NotFound: id != null
    }

    // Consumer 1: append the inbox row to ClickHouse. A redelivery sees the
    // stored status and stops, so a retry does not append twice.
    job ingestUsage(usageId: string) {
      on: tasks.usage
      retry: 2
      effects: store.fetch, store.update, analytics.append
      errors: none
    }

    // Consumer 2: aggregate the month, rate it in Go, render it in Python,
    // write the invoice row and bytes, mail it and queue the charge. Every
    // write is checked first, so a retry after a crash finishes the job
    // instead of billing twice.
    job settlePeriod(periodId: string) {
      on: tasks.close
      retry: 2
      effects: store.fetch, store.find, store.insert, store.update,
              analytics.select, files.putBytes, mail.send, tasks.publish,
              RaterApi.rate, DocumentApi.render
      errors: none
    }

    // Consumer 3: charge the invoice. The mock payment processor rejects the
    // first attempt with 503, so the retry is the observable path to paid.
    job charge(invoiceId: string) {
      on: tasks.invoice
      retry: 2
      effects: store.fetch, store.update, Payments.charge
      errors: none
    }
  }
}

// Go pricing engine. No store: the plan table is code, the input is the
// month's aggregate and the answer is integer cents.
service Rater : http {
  language: go

  contract {
    public op rate(plan: string, apiCalls: int, storageGb: int, egressGb: int) -> Quote {
      route: "POST /v1/rate"
      status: 200
      post: result.subtotalCents >= 0
    }

    public op ping() -> { ok: bool } {
      route: "GET /v1/rater/ping"
      post: result.ok
    }
  }
}

// Python document service. It owns the tax rule and the invoice layout; the
// Node consumer stores the returned bytes and totals.
service Documents : http {
  language: python

  contract {
    public op render(invoiceId: string, accountName: string, period: string, apiCalls: int, storageGb: int, egressGb: int, apiCents: int, storageCents: int, egressCents: int, subtotalCents: int) -> Rendered {
      route: "POST /v1/render"
      status: 200
      post: result.body != null
    }
  }
}

environment dev {
  bind store -> postgres(host: "db", port: 5432)
  bind tasks -> redis(host: "queue", port: 6379)
  bind files -> s3(host: "s3", port: 9000)
  bind analytics -> clickhouse
  bind mail -> mailpit
  bind uuid -> local
  bind RaterApi -> endpoint(url: "http://service-rater:3000")
  bind DocumentApi -> endpoint(url: "http://service-documents:3000")
  bind Payments -> endpoint(url: "http://localhost:8099")
  deploy docker
}

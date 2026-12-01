module open_banking_recon @0.1.0 {
  meta {
    owner: "@genry"
    status: "draft"
    since: "2026-12-01"
  }
}

use capability arcod.std.sql @1
use capability arcod.std.queue @1
use capability arcod.std.kv @1
use capability arcod.std.blob @1
use capability arcod.std.mail @1
use capability arcod.std.identity @1
use capability arcod.std.ids @1

// Treasury reconciliation for a bank account. The bank posts transactions, a
// Go screener dedupes references and counts velocity in Redis, a Python
// normalizer canonicalises the reference and computes the fee, and the Node
// edge matches the result against expected payments in Postgres, asks the
// bank's detail API about leftovers, mails a digest and writes a CSV report
// to S3.
//
//   Node edge  -> Postgres, Redis (queue + kv), S3, Keycloak, Mailpit, BankApi
//   Go screener-> Redis kv + queue
//   Python norm-> Redis kv + queue

type Account = {
  id: string,
  name: string,
  iban: string,
  currency: string,
  ownerId: string,
  ownerEmail: email,
  phase: string,
  createdAt: datetime
}

type Payment = {
  id: string,
  accountId: string,
  reference: string,
  amountCents: int,
  currency: string,
  counterparty: string,
  dueDate: datetime,
  phase: string
}

type BankTx = {
  id: string,
  accountId: string,
  externalId: string,
  bankRef: string,
  amountCents: int,
  currency: string,
  counterparty: string,
  valueDate: string,
  rawKey: string,
  phase: string,
  normalizedRef: string,
  feeCents: int,
  riskScore: int,
  flags: string,
  createdAt: datetime
}

type ReconRun = {
  id: string,
  accountId: string,
  period: string,
  matched: int,
  exceptions: int,
  amountCents: int,
  phase: string,
  createdAt: datetime
}

type ReconException = {
  id: string,
  runId: string,
  txId: string,
  reason: string,
  detail: string,
  createdAt: datetime
}

error Unauthorized
error Invalid
error NotFound
error Forbidden
error Conflict
error Unavailable

external service BankApi : http {
  contract {
    op detail(externalId: string) -> { narrative: string, riskScore: int } {
      route: "GET /v1/tx/:externalId"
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
  uses uuid: ids

  effects {
    allow store.insert, store.fetch, store.find, store.update, store.count,
          events.publish,
          cache.get, cache.set,
          files.putBytes, files.getBytes,
          mail.send, auth.actor, uuid.new,
          BankApi.detail
    deny net, fs, exec
  }

  rules {
    unique Account.iban
    unique Payment.reference
    unique BankTx.externalId
  }

  contract {
    auth op createAccount(name: string, iban: string, currency: string, ownerEmail: email) -> Account {
      route: "POST /v1/accounts"
      status: 201
      errors: Invalid, Conflict
      post: result.iban != null
      on error Invalid: iban != null
      on error Conflict: iban != null
    }

    auth op createPayment(accountId: string, reference: string, amountCents: int, currency: string, counterparty: string, dueDate: datetime) -> Payment {
      route: "POST /v1/accounts/:accountId/payments"
      status: 201
      errors: Invalid, NotFound, Forbidden, Conflict
      post: result.reference != null
      on error Invalid: reference != null
      on error NotFound: accountId != null
      on error Forbidden: accountId != null
      on error Conflict: reference != null
    }

    // The bank has no Keycloak token: the account id in the path is the
    // routing key, and externalId makes a replayed webhook a no-op.
    public op bankWebhook(accountId: string, externalId: string, bankRef: string, amountCents: int, currency: string, counterparty: string, valueDate: string) -> BankTx {
      route: "POST /v1/bank/:accountId/tx"
      status: 200
      errors: Invalid, NotFound
      post: result.externalId != null
      on error Invalid: externalId != null
      on error NotFound: accountId != null
    }

    auth op startReconcile(accountId: string, period: string) -> ReconRun {
      route: "POST /v1/accounts/:accountId/reconcile"
      status: 201
      errors: Invalid, NotFound, Forbidden, Conflict
      post: result.phase != null
      on error Invalid: period != null
      on error NotFound: accountId != null
      on error Forbidden: accountId != null
      on error Conflict: accountId != null
    }

    auth op transactions(accountId: string) -> list<BankTx> {
      route: "GET /v1/accounts/:accountId/transactions"
      status: 200
      errors: NotFound, Forbidden
      post: result != null
      on error NotFound: accountId != null
      on error Forbidden: accountId != null
    }

    auth op run(runId: string) -> ReconRun {
      route: "GET /v1/runs/:runId"
      status: 200
      errors: NotFound, Forbidden
      post: result.id != null
      on error NotFound: runId != null
      on error Forbidden: runId != null
    }

    auth op runReport(runId: string) -> bytes {
      route: "GET /v1/runs/:runId/report"
      status: 200
      errors: NotFound, Forbidden, Unavailable
      file: "text/csv", "reconciliation.csv"
      post: result != null
      on error NotFound: runId != null
      on error Forbidden: runId != null
      on error Unavailable: runId != null
    }

    job applyNormalized(txId: string, accountId: string, normalizedRef: string, feeCents: int, riskScore: int, flags: string) {
      on: events.normalized
      retry: 3
      effects: store.fetch, store.update
      errors: none
    }

    job reconcile(runId: string, accountId: string, period: string) {
      on: events.reconcile
      retry: 2
      effects: store.fetch, store.find, store.update, store.insert,
               files.putBytes, mail.send, BankApi.detail
      errors: none
    }
  }
}

// Go screener: the first reference seen in ten minutes passes; a repeat is
// flagged, and a burst on one account raises the risk score. The message goes
// on to the normalizer either way.
service Screener : http {
  language: go
  uses counters: kv
  uses events: queue

  effects {
    allow counters.get, counters.set, counters.counter, counters.del, events.publish
  }

  contract {
    public op ping() -> { ok: bool } {
      route: "GET /v1/ping"
      status: 200
      errors: none
      post: result.ok
    }

    job screen(txId: string, accountId: string, externalId: string, bankRef: string, amountCents: int, currency: string, expectedCurrency: string) {
      on: events.raw
      retry: 3
      effects: counters.get, counters.set, counters.counter, counters.del, events.publish
      errors: none
    }
  }
}

// Python normalizer: strips the bank's decorations from the reference, checks
// the currency and adds the flat fee. It owns the queue job, so the Node edge
// never parses bank references itself.
service Normalizer : http {
  language: python
  uses counters: kv
  uses events: queue

  effects {
    allow counters.get, counters.set, counters.counter, events.publish
  }

  contract {
    public op ping() -> { ok: bool } {
      route: "GET /v1/ping"
      status: 200
      errors: none
      post: result.ok
    }

    job normalize(txId: string, accountId: string, externalId: string, bankRef: string, amountCents: int, currency: string, expectedCurrency: string, flags: string, riskScore: int) {
      on: events.normalize
      retry: 3
      effects: counters.get, counters.set, counters.counter, events.publish
      errors: none
    }
  }
}

environment dev {
  bind store -> postgres(host: "db", port: 5432)
  bind events -> redis(host: "queue", port: 6379)
  bind cache -> redis(host: "queue", port: 6379)
  bind counters -> redis(host: "queue", port: 6379)
  bind files -> s3(host: "s3", port: 9000)
  bind mail -> mailpit
  bind auth -> keycloak(host: "idp", import: "realm.json")
  bind uuid -> local
  bind BankApi -> endpoint(url: "http://localhost:9099")
  deploy docker
}

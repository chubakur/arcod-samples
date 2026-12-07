module payment_ledger @0.1.0 {
  meta {
    owner: "@genry"
    status: draft
    since: "2026-12-07"
  }
}

use capability arcod.std.sql @1
use capability arcod.std.kv @1
use capability arcod.std.queue @1
use capability arcod.std.olap @1
use capability arcod.std.blob @1
use capability arcod.std.mail @1
use capability arcod.std.identity @1
use capability arcod.std.stream @1
use capability arcod.std.ids @1

// Payment Ledger: a small multi-currency account ledger with a real
// asynchronous pipeline rather than a CRUD service.
//
//   Api (Node)     the public door and the ledger writer: accounts, top-ups,
//                  transfers, statements, analytics rebuild and the live feed.
//                  A transfer is one transactional operation: two balances,
//                  two entries, a receipt object and one outbox message.
//   Guard (Go)     a consumer on transfer_recorded: reads the receipt object
//                  from S3 and the memo from the message, scans both with
//                  regexp for card numbers and private keys, and publishes a
//                  verdict. No SQL, no Node conventions.
//   Books (Python) a consumer on statement_requested: reads the account's
//                  entries from Postgres (sql + kv in one service), writes the
//                  CSV statement to S3 and publishes statement_ready.
//
// Six external systems: PostgreSQL, Redis (kv + queue + stream), MinIO/S3,
// ClickHouse, Keycloak and Mailpit, plus an FX-rate mock over HTTP. Three
// languages, three consumers.

type OpenInput = { currency: string, label: string }
type Account = {
  id: string,
  ownerId: string,
  ownerEmail: email,
  label: string,
  currency: string,
  balanceMinor: int,
  phase: string,
  createdAt: datetime,
  updatedAt: datetime
}
type AccountAck = {
  id: string,
  label: string,
  currency: string,
  ownerEmail: email,
  balanceMinor: int
}
type Entry = {
  id: string,
  accountId: string,
  transferId: string,
  direction: string,
  amountMinor: int,
  memo: string,
  idempotencyKey: string,
  createdAt: datetime
}
type Transfer = {
  id: string,
  fromAccountId: string,
  toAccountId: string,
  amountMinor: int,
  memo: string,
  phase: string,
  risk: int,
  findings: string,
  receiptKey: string,
  idempotencyKey: string,
  createdAt: datetime,
  updatedAt: datetime
}
type TransferAck = {
  id: string,
  phase: string,
  amountMinor: int,
  receiptKey: string,
  duplicated: bool
}
type TopUpAck = { entryId: string, balanceMinor: int, duplicated: bool }
type Quote = { pair: string, rateBps: int, source: string }
type Statement = {
  id: string,
  accountId: string,
  period: string,
  sourceKey: string,
  blobKey: string,
  rows: int,
  totalMinor: int,
  phase: string,
  createdAt: datetime,
  updatedAt: datetime
}
type StatementAck = { id: string, phase: string }
type Analytics = { period: string, count: int, volumeMinor: int }
type JobAck = { accepted: bool, topic: string }
type Echo = { method: string, path: string, suffix: string, query: string, apiKey: string, authenticated: string }
type Stats = { built: int, ok: bool }
type Receipt = { transferId: string, memo: string, at: string }

// One OLAP row per transfer. The rebuild job writes the whole batch in one
// insert; occurredAt is the declared order key.
type TransferEvent = {
  id: string,
  fromAccountId: string,
  toAccountId: string,
  amountMinor: int,
  phase: string,
  occurredAt: datetime
}

external service Fx : http {
  contract {
    op rate(input: { base: string, quote: string }) -> { pair: string, rateBps: int } {
      route: "POST /rate"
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
  uses cache: kv(ttl: 86400s)
  uses events: queue
  uses analytics: olap(orderBy: "occurredAt", ttl: 180d)
  uses files: blob
  uses mail: mail
  uses auth: identity
  uses live: stream
  uses uuid: ids

  effects {
    allow store.insert, store.fetch, store.find, store.update, store.updateWhere,
          store.count,
          cache.get, cache.set, cache.claim, cache.counter,
          events.publish,
          analytics.append, analytics.appendMany, analytics.select,
          files.put, files.get,
          mail.send, auth.actor, uuid.new, live.publish,
          Fx.rate
    deny net, fs, exec
  }

  contract {
    public op ping() -> { ok: bool } {
      route: "GET /v1/ping"
      status: 200
      errors: none
      post: result.ok
    }

    // The gateway probe: a wildcard route, the raw request and nothing else.
    // It exists to prove that a body can read method, path, query and headers.
    public op echo() -> Echo {
      route: "ANY /v1/echo/*"
      status: 200
      errors: none
      post: result.method != null
    }

    // The websocket handshake asks this body before 101. A private account
    // topic is joined only by the account owner.
    auth stream op canJoin(topic: string) -> bool {
      errors: Unauthorized
      post: result != null
    }

    auth op openAccount(currency: string, label: string) -> AccountAck {
      route: "POST /v1/accounts"
      status: 201
      effects: store.insert, mail.send, auth.actor, uuid.new
      errors: Unauthorized, Invalid
      post: result.id != null
      on error Unauthorized: currency != null
      on error Invalid: currency != null
    }

    auth op account(accountId: string) -> Account {
      route: "GET /v1/accounts/:accountId"
      status: 200
      effects: store.fetch, auth.actor
      errors: Unauthorized, NotFound, Forbidden
      post: result.id != null
      on error Unauthorized: accountId != null
      on error NotFound: accountId != null
      on error Forbidden: accountId != null
    }

    // transactional, and effects are declared only on the service: A126 must
    // see the insert through the service block (#107).
    auth transactional op topUp(accountId: string, amountMinor: int, idempotencyKey: string) -> TopUpAck {
      route: "POST /v1/accounts/:accountId/topups"
      status: 201
      errors: Unauthorized, Invalid, NotFound, Forbidden, Conflict
      post: result.entryId != null
      on error Unauthorized: accountId != null
      on error Invalid: amountMinor != null
      on error NotFound: accountId != null
      on error Forbidden: accountId != null
      on error Conflict: idempotencyKey != null
    }

    auth transactional op transfer(fromAccountId: string, toAccountId: string, amountMinor: int, memo: string, idempotencyKey: string) -> TransferAck {
      route: "POST /v1/transfers"
      status: 201
      errors: Unauthorized, Invalid, NotFound, Forbidden, Conflict, Unavailable
      post: result.id != null
      on error Unauthorized: fromAccountId != null
      on error Invalid: amountMinor != null
      on error NotFound: toAccountId != null
      on error Forbidden: fromAccountId != null
      on error Conflict: idempotencyKey != null
      on error Unavailable: fromAccountId != null
    }

    auth op transferDetail(transferId: string) -> Transfer {
      route: "GET /v1/transfers/:transferId"
      status: 200
      effects: store.fetch, auth.actor
      errors: Unauthorized, NotFound, Forbidden
      post: result.id != null
      on error Unauthorized: transferId != null
      on error NotFound: transferId != null
      on error Forbidden: transferId != null
    }

    // The external call is caught in the body: a dead rate provider answers a
    // documented fallback instead of a 500, and W048 stays quiet (#111).
    auth op quote(base: string, quote: string) -> Quote {
      route: "POST /v1/quote"
      status: 200
      effects: auth.actor, Fx.rate
      errors: Unauthorized, Invalid
      post: result.rateBps != null
      on error Unauthorized: base != null
      on error Invalid: base != null
    }

    auth op requestStatement(accountId: string, period: string) -> StatementAck {
      route: "POST /v1/statements"
      status: 202
      effects: store.fetch, store.find, store.insert, files.put, events.publish, auth.actor, uuid.new
      errors: Unauthorized, Invalid, NotFound, Forbidden
      post: result.id != null
      on error Unauthorized: accountId != null
      on error Invalid: period != null
      on error NotFound: accountId != null
      on error Forbidden: accountId != null
    }

    auth op statement(statementId: string) -> Statement {
      route: "GET /v1/statements/:statementId"
      status: 200
      effects: store.fetch, auth.actor
      errors: Unauthorized, NotFound, Forbidden
      post: result.id != null
      on error Unauthorized: statementId != null
      on error NotFound: statementId != null
      on error Forbidden: statementId != null
    }

    auth op analyticsSummary(period: string) -> Analytics {
      route: "GET /v1/analytics"
      status: 200
      effects: analytics.select, auth.actor
      errors: Unauthorized, Invalid
      post: result.period != null
      on error Unauthorized: period != null
      on error Invalid: period != null
    }

    auth op rebuildAnalytics(period: string) -> JobAck {
      route: "POST /v1/analytics/rebuild"
      status: 202
      effects: events.publish, auth.actor
      errors: Unauthorized, Invalid
      post: result.topic != null
      on error Unauthorized: period != null
      on error Invalid: period != null
    }

    job finalizeTransfer(transferId: string, verdict: string, risk: int, findings: string, at: string) {
      on: events.transfer_screened
      retry: 3
      effects: store.fetch, store.update, mail.send, live.publish
      errors: none
    }

    job loadAnalytics(period: string, at: string) {
      on: events.analytics_requested
      retry: 3
      effects: store.find, analytics.appendMany
      errors: none
    }

    job finalizeStatement(statementId: string, accountId: string, blobKey: string, rows: int, totalMinor: int, at: string) {
      on: events.statement_ready
      retry: 3
      effects: store.fetch, store.update, mail.send
      errors: none
    }
  }
}

service Guard : http {
  language: go
  uses files: blob
  uses events: queue

  effects {
    allow files.get, events.publish
  }

  contract {
    public op ping() -> { ok: bool } {
      route: "GET /v1/ping"
      status: 200
      errors: none
      post: result.ok
    }

    job screen(transferId: string, receiptKey: string, memo: string, at: string) {
      on: events.transfer_recorded
      retry: 3
      effects: files.get, events.publish
      errors: none
    }
  }
}

service Books : http {
  language: python
  uses cache: kv(ttl: 86400s)
  uses files: blob
  uses events: queue

  effects {
    allow cache.get, cache.set, cache.counter,
          files.put, files.get, events.publish
  }

  contract {
    public op ping() -> { ok: bool } {
      route: "GET /v1/ping"
      status: 200
      errors: none
      post: result.ok
    }

    public op stats() -> Stats {
      route: "GET /v1/stats"
      status: 200
      effects: cache.counter
      errors: none
      post: result.built != null
    }

    job statement(statementId: string, accountId: string, sourceKey: string, period: string, at: string) {
      on: events.statement_requested
      retry: 3
      effects: cache.counter, files.put, files.get, events.publish
      errors: none
    }
  }
}

environment dev {
  bind store -> postgres(host: "db", port: 5432)
  bind cache -> redis(host: "queue", port: 6379)
  bind events -> redis(host: "queue", port: 6379)
  bind live -> redis(host: "queue", port: 6379)
  bind analytics -> clickhouse(host: "olap", port: 8123)
  bind files -> s3(host: "s3", port: 9000)
  bind auth -> keycloak(host: "idp", import: "realm.json")
  bind mail -> mailpit
  bind uuid -> local
  bind Fx -> endpoint(url: "http://host.docker.internal:9097")
  deploy docker
}

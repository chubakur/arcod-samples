module vpp_dispatch @0.1.0 {
  meta {
    owner: "@genry"
    status: draft
    since: "2026-12-10"
  }
}

use capability arcod.std.sql @1
use capability arcod.std.kv @1
use capability arcod.std.queue @1
use capability arcod.std.blob @1
use capability arcod.std.mail @1
use capability arcod.std.identity @1
use capability arcod.std.olap @1
use capability arcod.std.stream @1
use capability arcod.std.hash @1
use capability arcod.std.ids @1

// A virtual power plant: an operator aggregates batteries and flexible loads,
// nominates an hourly plan per site, meters delivered energy in windows, and
// settles the imbalance against the day-ahead nomination.
//
//   Api (Node)       the door and the only SQL writer: sites, windows,
//                    settlements, dispatch commands; the machine key of a site
//                    is a sha256 digest, never the key itself. It also has the
//                    operator live board (websocket) and the three jobs that
//                    connect the chain.
//   Tracker (Go)     consumer on telemetry: sums the window's Wh into one raw
//                    Redis counter, writes the meter snapshot to S3 when the
//                    last reading lands, appends the hour to ClickHouse and
//                    reports window_closed.
//   Settler (Python) consumer on settle_requested: reads the snapshot and the
//                    S3 plan, prices the imbalance, calls the grid operator
//                    over HTTP, writes the settlement CSV and answers settled.
//
// The chain crosses all three runtimes and every hand-off is a queue message
// or an S3 object. External systems: PostgreSQL, Redis (queue + kv), MinIO/S3,
// Keycloak, Mailpit, ClickHouse, and the grid operator mock. Seven.

error Unauthorized
error Forbidden
error NotFound
error Invalid
error Conflict
error Unavailable

type Site = {
  id: string,
  code: string,
  name: string,
  kind: string,
  capacityKw: int,
  tariffCentsPerKwh: int,
  keyHash: string,
  ownerEmail: email,
  planKey: string,
  state: string,
  createdAt: datetime
}

type SiteView = {
  id: string,
  code: string,
  name: string,
  kind: string,
  capacityKw: int,
  tariffCentsPerKwh: int,
  ownerEmail: email,
  planKey: string,
  state: string,
  createdAt: datetime
}

type SiteList = { items: list<SiteView>, total: int }
type SiteRegistered = { site: SiteView, siteKey: string }

type Window = {
  id: string,
  siteId: string,
  hour: int,
  planKw: int,
  planKey: string,
  totalWh: int,
  readings: int,
  snapshotKey: string,
  state: string,
  createdAt: datetime
}

type WindowView = {
  id: string,
  siteId: string,
  hour: int,
  planKw: int,
  totalWh: int,
  readings: int,
  snapshotKey: string,
  state: string,
  createdAt: datetime
}

type Settlement = {
  id: string,
  windowId: string,
  siteId: string,
  hour: int,
  meteredWh: int,
  plannedWh: int,
  imbalanceWh: int,
  amountCents: int,
  csvKey: string,
  gridRef: string,
  state: string,
  createdAt: datetime
}

type SettlementView = {
  id: string,
  windowId: string,
  siteId: string,
  hour: int,
  meteredWh: int,
  plannedWh: int,
  imbalanceWh: int,
  amountCents: int,
  csvKey: string,
  gridRef: string,
  state: string,
  createdAt: datetime
}

type Command = {
  id: string,
  siteId: string,
  targetKw: int,
  minutes: int,
  phase: string,
  note: string,
  createdAt: datetime,
  ackedAt: datetime?
}

type CommandView = {
  id: string,
  siteId: string,
  targetKw: int,
  minutes: int,
  phase: string,
  note: string,
  createdAt: datetime,
  ackedAt: datetime?
}

type Board = {
  sites: int,
  openWindows: int,
  settled: int,
  issuedCommands: int,
  meteredWh: int
}

// Queue payloads. One reading of a meter; last marks the end of the window.
type TelemetryEvent = {
  readingId: string,
  windowId: string,
  siteId: string,
  hour: int,
  wh: int,
  last: bool,
  occurredAt: datetime
}

type WindowClosed = {
  windowId: string,
  siteId: string,
  hour: int,
  totalWh: int,
  readings: int,
  snapshotKey: string,
  occurredAt: datetime
}

type SettleRequest = {
  settlementId: string,
  windowId: string,
  siteId: string,
  hour: int,
  snapshotKey: string,
  planKey: string,
  totalWh: int,
  tariffCentsPerKwh: int,
  occurredAt: datetime
}

type SettledEvent = {
  settlementId: string,
  meteredWh: int,
  plannedWh: int,
  imbalanceWh: int,
  amountCents: int,
  csvKey: string,
  gridRef: string,
  occurredAt: datetime
}

type DispatchRequest = {
  commandId: string,
  siteId: string,
  targetKw: int,
  minutes: int,
  occurredAt: datetime
}

type CommandTimeout = { commandId: string, occurredAt: datetime }

type BoardEvent = {
  kind: string,
  refId: string,
  detail: string,
  occurredAt: datetime
}

// The analytical row Go appends; Node reads it back for the board.
type TelemetryHour = {
  windowId: string,
  siteId: string,
  hour: int,
  wh: int,
  readings: int,
  occurredAt: datetime
}

type TelemetryAck = { windowId: string, accepted: bool }
type DispatchAck = { id: string, phase: string }
type Ack = { ok: bool }

// The grid operator: the imbalance of a settled hour is reported to it, and
// only a reference from it closes the settlement as ready.
external service Grid : http {
  contract {
    op imbalance(windowId: string, siteId: string, imbalanceWh: int, amountCents: int) -> {
      accepted: bool, reference: string
    } {
      route: "POST /imbalance"
    }
  }
}

service Api : http {
  uses store: sql
  uses events: queue
  uses files: blob
  uses mail: mail
  uses auth: identity
  uses hasher: hash
  uses live: stream
  uses analytics: olap(orderBy: "occurredAt", ttl: 3650d)
  uses uuid: ids

  roles: operator

  effects {
    allow store.insert, store.fetch, store.find, store.count, store.update,
          events.publish, events.publishLater,
          files.put, files.get, files.getBytes,
          mail.send, auth.actor, hasher.digest, uuid.new,
          live.publish, analytics.select
    deny net, fs, exec
  }

  rules {
    unique Site.code
    unique Window.(siteId, hour)
    unique Settlement.windowId
    index Command.siteId
    index Window.siteId
  }

  contract {
    public op ping() -> { ok: bool } {
      route: "GET /v1/ping"
      status: 200
      errors: none
      post: result.ok
    }

    // The operator onboards a site: the day-ahead nomination (24 setpoints) is
    // sealed into S3, and the meter key is answered once — only its digest is
    // stored. A repeated code is 409.
    auth op registerSite(code: string, name: string, kind: string, capacityKw: int, tariffCentsPerKwh: int, ownerEmail: email) -> SiteRegistered {
      route: "POST /v1/sites"
      roles: operator
      status: 201
      effects: store.insert, files.put, auth.actor, hasher.digest, uuid.new
      errors: Unauthorized, Forbidden, Invalid, Conflict
      post: result.site.id != null
      on error Unauthorized: code != null
      on error Forbidden: code != null
      on error Invalid: code != null
      on error Conflict: code != null
    }

    auth op listSites() -> SiteList {
      route: "GET /v1/sites"
      roles: operator
      status: 200
      effects: store.find, store.count, auth.actor
      errors: Unauthorized, Forbidden
      post: result.total >= 0
      on error Unauthorized: result != null
      on error Forbidden: result != null
    }

    // An operator opens an hourly measurement window against the nomination.
    auth op openWindow(siteId: string, hour: int) -> WindowView {
      route: "POST /v1/sites/:siteId/windows"
      roles: operator
      status: 201
      effects: store.fetch, store.insert, auth.actor, uuid.new
      errors: Unauthorized, Forbidden, NotFound, Invalid, Conflict, Unavailable
      post: result.id != null
      on error Unauthorized: siteId != null
      on error Forbidden: siteId != null
      on error NotFound: siteId != null
      on error Invalid: hour != null
      on error Conflict: siteId != null
      on error Unavailable: siteId != null
    }

    // The meter pushes one reading; the last one closes the window. The site
    // key travels in x-site-key and is compared by digest, never stored raw.
    public op telemetry(windowId: string, wh: int, last: bool) -> TelemetryAck {
      route: "POST /v1/telemetry"
      status: 202
      effects: store.fetch, events.publish, hasher.digest, uuid.new
      errors: Unauthorized, NotFound, Invalid, Conflict
      post: result.accepted
      on error Unauthorized: windowId != null
      on error NotFound: windowId != null
      on error Invalid: wh != null
      on error Conflict: windowId != null
    }

    auth op window(windowId: string) -> WindowView {
      route: "GET /v1/windows/:windowId"
      roles: operator
      status: 200
      effects: store.fetch, auth.actor
      errors: Unauthorized, Forbidden, NotFound
      post: result.id != null
      on error Unauthorized: windowId != null
      on error Forbidden: windowId != null
      on error NotFound: windowId != null
    }

    // A setpoint goes to the site agent through the queue, the board hears it
    // live, and a delayed message expires the command if nobody acks it.
    auth op issueDispatch(siteId: string, targetKw: int, minutes: int) -> DispatchAck {
      route: "POST /v1/sites/:siteId/dispatch"
      roles: operator
      status: 202
      effects: store.fetch, store.insert, events.publish, events.publishLater,
               auth.actor, uuid.new, live.publish
      errors: Unauthorized, Forbidden, NotFound, Invalid
      post: result.id != null
      on error Unauthorized: siteId != null
      on error Forbidden: siteId != null
      on error NotFound: siteId != null
      on error Invalid: targetKw != null
    }

    // The site agent confirms it applied the setpoint. Another site's key is
    // NotFound: the command belongs to one meter, not to the fleet.
    public op ackCommand(commandId: string, note: string) -> CommandView {
      route: "POST /v1/commands/:commandId/ack"
      status: 200
      effects: store.fetch, store.update, hasher.digest, live.publish
      errors: Unauthorized, NotFound, Conflict, Invalid
      post: result.id != null
      on error Unauthorized: commandId != null
      on error NotFound: commandId != null
      on error Conflict: commandId != null
      on error Invalid: commandId != null
    }

    auth op command(commandId: string) -> CommandView {
      route: "GET /v1/commands/:commandId"
      roles: operator
      status: 200
      effects: store.fetch, auth.actor
      errors: Unauthorized, Forbidden, NotFound
      post: result.id != null
      on error Unauthorized: commandId != null
      on error Forbidden: commandId != null
      on error NotFound: commandId != null
    }

    // The settlement of one window: the operator follows a window it opened
    // without listing the ledger.
    auth op windowSettlement(windowId: string) -> SettlementView {
      route: "GET /v1/windows/:windowId/settlement"
      roles: operator
      status: 200
      effects: store.find, auth.actor
      errors: Unauthorized, Forbidden, NotFound
      post: result.id != null
      on error Unauthorized: windowId != null
      on error Forbidden: windowId != null
      on error NotFound: windowId != null
    }

    auth op settlement(settlementId: string) -> SettlementView {
      route: "GET /v1/settlements/:settlementId"
      roles: operator
      status: 200
      effects: store.fetch, auth.actor
      errors: Unauthorized, Forbidden, NotFound
      post: result.id != null
      on error Unauthorized: settlementId != null
      on error Forbidden: settlementId != null
      on error NotFound: settlementId != null
    }

    // The priced CSV, straight from S3: the settlement file the operator
    // forwards to the grid desk.
    auth op settlementCsv(settlementId: string) -> bytes {
      route: "GET /v1/settlements/:settlementId/csv"
      roles: operator
      file: "text/csv", "settlement.csv"
      effects: store.fetch, files.getBytes, auth.actor
      errors: Unauthorized, Forbidden, NotFound
      post: result != null
      on error Unauthorized: settlementId != null
      on error Forbidden: settlementId != null
      on error NotFound: settlementId != null
    }

    auth op board() -> Board {
      route: "GET /v1/board"
      roles: operator
      status: 200
      effects: store.count, analytics.select, auth.actor
      errors: Unauthorized, Forbidden
      post: result.sites >= 0
      on error Unauthorized: result != null
      on error Forbidden: result != null
    }

    // The live board is private: only an operator token joins the topic.
    auth stream op canJoin(topic: string) -> bool {
      effects: auth.actor
      errors: Unauthorized
      post: result != null
    }

    // Go closed a window: the row keeps the totals and a settlement is opened
    // for the Settler.
    job applyWindowClosed(windowId: string, totalWh: int, readings: int, snapshotKey: string) {
      on: events.window_closed
      retry: 3
      effects: store.fetch, store.insert, store.update, events.publish
      errors: none
    }

    // Python priced the hour: the row is final, the operator gets the letter
    // and the live board hears the settlement.
    job applySettled(settlementId: string, meteredWh: int, plannedWh: int, imbalanceWh: int, amountCents: int, csvKey: string, gridRef: string) {
      on: events.settled
      retry: 3
      effects: store.fetch, store.update, mail.send, live.publish
      errors: none
    }

    // The delayed guard of a dispatch: an unacked command expires.
    job expireCommand(commandId: string) {
      on: events.command_timeout
      retry: 2
      effects: store.fetch, store.update, live.publish
      errors: none
    }
  }
}

// Go sums a window without reading a table: one raw Redis counter shared with
// Node and Python, one snapshot object, one analytical row. No SQL.
service Tracker : http {
  language: go
  uses events: queue
  uses files: blob
  uses cache: kv
  uses analytics: olap(orderBy: "occurredAt", ttl: 3650d)

  effects {
    allow cache.counter, files.getBytes, files.put,
          analytics.append, events.publish
  }

  contract {
    public op ping() -> { ok: bool } {
      route: "GET /v1/ping"
      status: 200
      errors: none
      post: result.ok
    }

    job aggregate(readingId: string, windowId: string, siteId: string, hour: int, wh: int, last: bool) {
      on: events.telemetry
      retry: 3
      effects: cache.counter, files.put, analytics.append, events.publish
      errors: none
    }
  }
}

// Python is the settler: no SQL, no queue writes of its own rows, only S3, the
// grid operator and the priced event. A grid refusal raises, so the job
// retries instead of booking a settlement nobody accepted.
service Settler : http {
  language: python
  uses events: queue
  uses files: blob

  effects {
    allow files.get, files.put, events.publish, Grid.imbalance
  }

  contract {
    public op ping() -> { ok: bool } {
      route: "GET /v1/ping"
      status: 200
      errors: none
      post: result.ok
    }

    job settle(settlementId: string, windowId: string, siteId: string, hour: int, snapshotKey: string, planKey: string, totalWh: int, tariffCentsPerKwh: int) {
      on: events.settle_requested
      retry: 3
      effects: files.get, files.put, events.publish, Grid.imbalance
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
  bind analytics -> clickhouse(host: "olap", port: 8123)
  bind hasher -> local
  bind live -> redis(host: "queue", port: 6379)
  bind uuid -> local
  bind Grid -> endpoint(url: "http://host.docker.internal:9098")
  deploy docker
}

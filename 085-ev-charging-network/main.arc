module ev_charging_network @0.1.0 {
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
use capability arcod.std.olap @1
use capability arcod.std.ids @1

// An EV charging network with roaming. A driver authorizes at a station through
// the roaming partner, charges, and stops; Go audits the meter delta from the
// S3 manifest, the partner posts a charge detail record (CDR), Python matches
// it against the session and later builds the operator statement from the same
// manifests, and Node owns every SQL row and the live analytics row.
//
//   Api (Node)       the door and the only SQL writer: stations, sessions,
//                    CDRs, invoices, mail, the ClickHouse row.
//   Auditor (Go)     consumer on session_stopped: reads the manifest, checks
//                    the meter delta against power x time, writes an audit.
//   Settler (Python) two consumers: matches a roaming CDR to a session and
//                    builds the operator's monthly CSV statement from S3.
//
// External systems: PostgreSQL, Redis (queue + kv), MinIO/S3, Keycloak,
// Mailpit, ClickHouse and the roaming-hub mock. Seven, three runtimes.

type Station = {
  id: string,
  operatorId: string,
  operatorEmail: email,
  name: string,
  address: string,
  powerKw: int,
  priceCentsPerKwh: int,
  connector: string,
  status: string,
  createdAt: datetime,
  updatedAt: datetime
}

type StationView = {
  id: string,
  name: string,
  address: string,
  powerKw: int,
  priceCentsPerKwh: int,
  connector: string,
  status: string
}

type Session = {
  id: string,
  stationId: string,
  operatorId: string,
  startedBy: string,
  driverId: string,
  driverEmail: email,
  meterStart: int,
  meterEnd: int,
  energyWh: int,
  durationSec: int,
  priceCents: int,
  status: string,
  auditVerdict: string,
  auditNotes: string,
  auditKey: string,
  manifestKey: string,
  createdAt: datetime,
  endedAt: datetime?
}

type Cdr = {
  id: string,
  externalId: string,
  stationId: string,
  sessionId: string,
  energyWh: int,
  amountCents: int,
  status: string,
  note: string,
  createdAt: datetime
}

type Invoice = {
  id: string,
  operatorId: string,
  operatorEmail: email,
  period: string,
  sessions: int,
  energyWh: int,
  amountCents: int,
  status: string,
  csvKey: string,
  createdAt: datetime
}

type EnergyEvent = {
  sessionId: string,
  stationId: string,
  operatorId: string,
  period: string,
  energyWh: int,
  priceCents: int,
  occurredAt: datetime
}

type StationList = { items: list<StationView>, total: int }
type CdrList = { items: list<Cdr>, total: int }
type StationAck = { id: string, name: string, status: string }
type SessionAck = { id: string, stationId: string, status: string, energyWh: int, priceCents: int }
type CdrAck = { id: string, externalId: string, status: string }
type SettlementAck = { id: string, period: string, status: string }
type Analytics = { period: string, sessions: int, energyWh: int, amountCents: int }
type Stats = { stations: int, sessions: int, matchedCdrs: int, disputedCdrs: int, energyWh: int }

// The roaming partner decides whether a driver may start at this station. A
// refusal is a 403 from the hub; the door turns it into a declared Forbidden.
external service Roaming : http {
  contract {
    op authorize(driverToken: string, stationId: string) -> {
      allowed: bool, driverId: string, driverEmail: string
    } {
      route: "POST /authorize"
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
  uses analytics: olap(orderBy: "occurredAt", ttl: 365d)
  uses uuid: ids

  effects {
    allow store.insert, store.fetch, store.find, store.update, store.updateWhere, store.count,
          events.publish,
          files.put,
          mail.send, auth.actor, uuid.new,
          analytics.append, analytics.select,
          Roaming.authorize
    deny net, fs, exec
  }

  rules {
    unique Cdr.externalId
    index Session.operatorId
    index Session.stationId
    index Station.operatorId
  }

  contract {
    public op ping() -> { ok: bool } {
      route: "GET /v1/ping"
      status: 200
      errors: none
      post: result.ok
    }

    // The operator registers a station. The price is stored in cents per kWh,
    // never in a float, and the station starts available.
    auth op registerStation(name: string, address: string, powerKw: int, priceCentsPerKwh: int, connector: string) -> StationAck {
      route: "POST /v1/stations"
      status: 201
      effects: store.insert, auth.actor, uuid.new
      errors: Unauthorized, Forbidden, Invalid
      post: result.id != null
      on error Unauthorized: name != null
      on error Forbidden: name != null
      on error Invalid: powerKw != null
    }

    // Public: a driver has to see a station before signing in.
    public op stations() -> StationList {
      route: "GET /v1/stations"
      status: 200
      effects: store.find, store.count
      errors: none
      post: result.total >= 0
    }

    // Start is one claim, not a read-then-write: two drivers racing for the
    // same connector cannot both win. The roaming hub is the authority on the
    // driver identity; the token from the app only proves who pressed start.
    auth op startSession(stationId: string, meterStart: int, roamingToken: string) -> SessionAck {
      route: "POST /v1/sessions"
      status: 201
      effects: store.fetch, store.insert, store.update, store.updateWhere,
               auth.actor, uuid.new, Roaming.authorize
      errors: Unauthorized, NotFound, Forbidden, Conflict, Invalid, Unavailable
      post: result.status != null
      on error Unauthorized: stationId != null
      on error NotFound: stationId != null
      on error Forbidden: roamingToken != null
      on error Conflict: stationId != null
      on error Invalid: meterStart != null
      on error Unavailable: roamingToken != null
    }

    // Stop closes the meter, prices the session from the station tariff, writes
    // the manifest for Go and Python, and appends one ClickHouse row. The audit
    // and the receipt happen in a job, not in this request.
    auth op stopSession(sessionId: string, meterEnd: int) -> SessionAck {
      route: "POST /v1/sessions/:sessionId/stop"
      status: 200
      effects: store.fetch, store.update, files.put,
               events.publish, auth.actor, analytics.append
      errors: Unauthorized, NotFound, Forbidden, Conflict, Invalid
      post: result.status != null
      on error Unauthorized: sessionId != null
      on error NotFound: sessionId != null
      on error Forbidden: sessionId != null
      on error Conflict: sessionId != null
      on error Invalid: meterEnd != null
    }

    auth op session(sessionId: string) -> Session {
      route: "GET /v1/sessions/:sessionId"
      status: 200
      effects: store.fetch, auth.actor
      errors: Unauthorized, NotFound, Forbidden
      post: result.id != null
      on error Unauthorized: sessionId != null
      on error NotFound: sessionId != null
      on error Forbidden: sessionId != null
    }

    // The roaming partner posts a CDR for a station it thinks it used. The door
    // stores it and hands the candidate manifests to Python; matching is not a
    // string comparison on an id the partner may not have.
    auth op receiveCdr(externalId: string, stationId: string, energyWh: int, amountCents: int) -> CdrAck {
      route: "POST /v1/roaming/cdrs"
      status: 201
      effects: store.fetch, store.find, store.insert,
               events.publish, auth.actor, uuid.new
      errors: Unauthorized, Forbidden, NotFound, Invalid, Conflict
      post: result.id != null
      on error Unauthorized: externalId != null
      on error Forbidden: externalId != null
      on error NotFound: stationId != null
      on error Invalid: energyWh != null
      on error Conflict: externalId != null
    }

    auth op cdrs() -> CdrList {
      route: "GET /v1/roaming/cdrs"
      status: 200
      effects: store.find, store.count, auth.actor
      errors: Unauthorized, Forbidden
      post: result.total >= 0
      on error Unauthorized: result != null
      on error Forbidden: result != null
    }

    // Settlement is asynchronous: the request stamps the invoice as building
    // and hands Python the manifest keys. It is idempotent per period only in
    // the sense that a second call creates another invoice; the jobs are.
    auth op createSettlement(period: string) -> SettlementAck {
      route: "POST /v1/settlements"
      status: 202
      effects: store.find, store.insert, events.publish, auth.actor, uuid.new
      errors: Unauthorized, Forbidden, Invalid
      post: result.id != null
      on error Unauthorized: period != null
      on error Forbidden: period != null
      on error Invalid: period != null
    }

    auth op invoice(invoiceId: string) -> Invoice {
      route: "GET /v1/invoices/:invoiceId"
      status: 200
      effects: store.fetch, auth.actor
      errors: Unauthorized, NotFound, Forbidden
      post: result.id != null
      on error Unauthorized: invoiceId != null
      on error NotFound: invoiceId != null
      on error Forbidden: invoiceId != null
    }

    // The operational read model: ClickHouse, not the SQL rows.
    auth op analytics(period: string) -> Analytics {
      route: "GET /v1/analytics"
      status: 200
      effects: analytics.select, auth.actor
      errors: Unauthorized, Forbidden, Invalid
      post: result.period != null
      on error Unauthorized: period != null
      on error Forbidden: period != null
      on error Invalid: period != null
    }

    auth op stats() -> Stats {
      route: "GET /v1/stats"
      status: 200
      effects: store.count, store.find, auth.actor
      errors: Unauthorized, Forbidden
      post: result.stations >= 0
      on error Unauthorized: result != null
      on error Forbidden: result != null
    }

    // The audit verdict arrives from Go. A pass settles the session and mails a
    // receipt; a review keeps the money but names the reason.
    job applyAudit(sessionId: string, verdict: string, notes: string, auditKey: string) {
      on: events.session_audited
      retry: 3
      effects: store.fetch, store.update, mail.send
      errors: none
    }

    // Matching is Python's answer. The row moves once; a redelivery is a no-op.
    job applyCdr(cdrId: string, result: string, sessionId: string, note: string) {
      on: events.cdr_result
      retry: 3
      effects: store.fetch, store.update, mail.send
      errors: none
    }

    job finishStatement(invoiceId: string, sessions: int, energyWh: int, amountCents: int, csvKey: string) {
      on: events.statement_ready
      retry: 3
      effects: store.fetch, store.update, mail.send
      errors: none
    }
  }
}

// Go owns no table. It reads the S3 manifest byte-for-byte, compares the meter
// delta with the physical ceiling (a 15-minute floor absorbs clock skew in the
// demo), writes the audit object and answers on the queue.
service Auditor : http {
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

    job auditSession(sessionId: string, stationId: string, operatorId: string, powerKw: int, durationSec: int, energyWh: int, meterStart: int, meterEnd: int, manifestKey: string) {
      on: events.session_stopped
      retry: 3
      effects: files.get, files.put, events.publish, cache.counter
      errors: none
    }
  }
}

// Python is the roaming desk. matchCdr reads the candidate manifests Node sent
// and picks the closest session; buildStatement reads the same manifests again
// and writes the operator's CSV. It owns no SQL table.
service Settler : http {
  language: python
  uses events: queue
  uses files: blob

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

    job matchCdr(cdrId: string, stationId: string, energyWh: int, amountCents: int, candidateKeys: list<string>) {
      on: events.cdr_received
      retry: 3
      effects: files.get, events.publish
      errors: none
    }

    job buildStatement(invoiceId: string, operatorId: string, period: string, keys: list<string>) {
      on: events.settlement_requested
      retry: 3
      effects: files.get, files.put, events.publish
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
  bind uuid -> local
  bind Roaming -> endpoint(url: "http://host.docker.internal:9098")
  deploy docker
}

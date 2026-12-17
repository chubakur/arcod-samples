module waste_registry @0.1.0 {
  meta {
    owner: "@genry"
    status: draft
    since: "2026-12-17"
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

// Waste registry: licensed haulers submit waste manifests for landfill sites.
// Node Api is the door and the only SQL writer: it validates the hauler
// licence, snapshots the manifest to S3 and publishes manifest_submitted. Go
// Inspector reads the manifest and site snapshots, checks the waste class
// against the hauler licence and the site permit and enforces the daily site
// weight quota atomically in Redis KV, then writes checked/<manifestId>.json.
// Python Monitor calls the external LandfillGate service to issue a disposal
// ticket, computes the fee (site tariff plus the gate eco levy), writes the
// ticket JSON/CSV to S3, appends an EcoMetric to ClickHouse and publishes
// ticket_ready. A Node job fences the manifest, records the Disposal row,
// updates site counters and mails the hauler. The regulator publishes the
// site report CSV from S3.
//
//   Api (Node)       HTTP door, SQL state, S3 snapshots/CSV, mail.
//   Inspector (Go)   consumer on manifest_submitted: class + daily quota.
//   Monitor (Py)     consumer on manifest_checked: LandfillGate ticket, fee,
//                    ticket JSON/CSV, ClickHouse EcoMetric.
//   Api job          consumer on ticket_ready: fence, Disposal, site
//                    counters, decision mail.
//
// External systems: PostgreSQL, Redis (cache + queue), MinIO/S3, Keycloak,
// Mailpit, ClickHouse and the LandfillGate HTTP mock. Seven. Three languages,
// three consumers.

error Unauthorized status 401
error Forbidden status 403
error NotFound status 404
error Invalid status 400
error Conflict status 409

type Carrier = {
  id: string,
  code: string,
  name: string,
  licenseNo: string,
  licenseUntil: string,
  classes: string,
  email: email,
  createdAt: datetime,
  updatedAt: datetime
}

type Site = {
  id: string,
  code: string,
  name: string,
  dailyLimitKg: int,
  acceptedClasses: string,
  priceCentsPerKg: int,
  manifests: int,
  acceptedKg: int,
  rejectedKg: int,
  feeCents: int,
  createdAt: datetime,
  updatedAt: datetime
}

type Manifest = {
  id: string,
  siteId: string,
  siteCode: string,
  carrierId: string,
  carrierEmail: email,
  carrierCode: string,
  reference: string,
  wasteClass: string,
  weightKg: int,
  state: string,
  acceptedKg: int,
  rejectedKg: int,
  reason: string,
  ticketNo: string,
  gate: string,
  levyCents: int,
  feeCents: int,
  checkedKey: string,
  ticketKey: string,
  csvKey: string,
  createdAt: datetime,
  updatedAt: datetime
}

type Disposal = {
  id: string,
  manifestId: string,
  siteId: string,
  siteCode: string,
  carrierId: string,
  carrierEmail: email,
  carrierCode: string,
  reference: string,
  wasteClass: string,
  weightKg: int,
  acceptedKg: int,
  rejectedKg: int,
  state: string,
  reason: string,
  ticketNo: string,
  gate: string,
  levyCents: int,
  feeCents: int,
  checkedKey: string,
  ticketKey: string,
  csvKey: string,
  createdAt: datetime
}

type EcoMetric = {
  id: string,
  manifestId: string,
  siteId: string,
  siteCode: string,
  carrierCode: string,
  reference: string,
  wasteClass: string,
  weightKg: int,
  acceptedKg: int,
  rejectedKg: int,
  state: string,
  ticketNo: string,
  feeCents: int,
  recordedAt: datetime
}

type ManifestAck = {
  manifestId: string,
  manifestKey: string,
  reference: string,
  weightKg: int
}

type ReportAck = {
  siteId: string,
  rows: int,
  key: string
}

type Board = {
  carriers: int,
  sites: int,
  manifests: int,
  disposals: int,
  accepted: int,
  partial: int,
  rejected: int,
  acceptedKg: int,
  rejectedKg: int,
  feeCents: int,
  metrics: int
}

type TicketRequest = {
  siteCode: string,
  wasteClass: string,
  acceptedKg: int
}

type Ticket = {
  ticketNo: string,
  gate: string,
  levyCents: int
}

external service LandfillGate : http {
  contract {
    op issueTicket(request: TicketRequest) -> Ticket {
      route: "POST /v1/ticket"
    }
  }
}

service Api : http {
  uses store: sql
  uses cache: kv(ttl: 2592000s)
  uses events: queue
  uses files: blob
  uses analytics: olap(orderBy: "recordedAt", ttl: 365d)
  uses mail: mail
  uses auth: identity
  uses uuid: ids

  roles: carrier, regulator, admin

  effects {
    allow store.insert, store.fetch, store.find, store.update, store.updateWhere,
          store.count, store.aggregate,
          cache.claim,
          events.publish,
          files.put, files.getBytes,
          analytics.select,
          mail.send,
          auth.actor,
          uuid.new
    deny net, fs, exec
  }

  rules {
    unique Carrier.code
    unique Site.code
    unique Manifest.(carrierId, reference)
    unique Disposal.manifestId
    index Manifest.siteId
    index Manifest.state
    index Disposal.siteId
  }

  contract {
    public op ping() -> { ok: bool } {
      route: "GET /v1/ping"
      status: 200
      errors: none
      post: result.ok
    }

    auth op registerCarrier(name: string, code: string, licenseNo: string,
                            licenseUntil: string, classes: string) -> Carrier {
      route: "POST /v1/carriers"
      roles: carrier
      status: 201
      effects: store.fetch, store.find, store.insert, auth.actor
      errors: Unauthorized, Forbidden, Invalid, Conflict
      post: result.id != null
      on error Unauthorized: name != null
      on error Forbidden: name != null
      on error Invalid: name != null
      on error Conflict: name != null
    }

    auth op carrier() -> Carrier {
      route: "GET /v1/carrier"
      roles: carrier
      status: 200
      effects: store.fetch, auth.actor
      errors: Unauthorized, Forbidden, NotFound
      post: result.id != null
      on error Unauthorized: result != null
      on error Forbidden: result != null
      on error NotFound: result != null
    }

    auth op registerSite(name: string, code: string, dailyLimitKg: int,
                         acceptedClasses: string, priceCentsPerKg: int) -> Site {
      route: "POST /v1/sites"
      roles: regulator, admin
      status: 201
      effects: store.find, store.insert, files.put, auth.actor, uuid.new
      errors: Unauthorized, Forbidden, Invalid, Conflict
      post: result.id != null
      on error Unauthorized: name != null
      on error Forbidden: name != null
      on error Invalid: name != null
      on error Conflict: name != null
    }

    auth op sites() -> list<Site> {
      route: "GET /v1/sites"
      roles: carrier, regulator, admin
      status: 200
      effects: store.find, auth.actor
      errors: Unauthorized, Forbidden
      post: result != null
      on error Unauthorized: result != null
      on error Forbidden: result != null
    }

    auth op site(siteId: string) -> Site {
      route: "GET /v1/sites/:siteId"
      roles: carrier, regulator, admin
      status: 200
      effects: store.fetch, auth.actor
      errors: Unauthorized, Forbidden, NotFound
      post: result.id != null
      on error Unauthorized: siteId != null
      on error Forbidden: siteId != null
      on error NotFound: siteId != null
    }

    auth op submitManifest(siteId: string, reference: string,
                           wasteClass: string, weightKg: int) -> ManifestAck {
      route: "POST /v1/sites/:siteId/manifests"
      roles: carrier
      status: 201
      effects: store.fetch, store.insert, cache.claim, files.put,
              events.publish, auth.actor, uuid.new
      errors: Unauthorized, Forbidden, NotFound, Invalid, Conflict
      post: result.manifestId != null
      on error Unauthorized: reference != null
      on error Forbidden: reference != null
      on error NotFound: reference != null
      on error Invalid: reference != null
      on error Conflict: reference != null
    }

    auth op manifest(manifestId: string) -> Manifest {
      route: "GET /v1/manifests/:manifestId"
      roles: carrier, regulator, admin
      status: 200
      effects: store.fetch, auth.actor
      errors: Unauthorized, Forbidden, NotFound
      post: result.id != null
      on error Unauthorized: manifestId != null
      on error Forbidden: manifestId != null
      on error NotFound: manifestId != null
    }

    auth op manifestCsv(manifestId: string) -> bytes {
      route: "GET /v1/manifests/:manifestId/ticket.csv"
      roles: carrier, regulator, admin
      file: "text/csv", "ticket.csv"
      effects: store.fetch, files.getBytes, auth.actor
      errors: Unauthorized, Forbidden, NotFound
      post: result != null
      on error Unauthorized: manifestId != null
      on error Forbidden: manifestId != null
      on error NotFound: manifestId != null
    }

    auth op publishReport(siteId: string) -> ReportAck {
      route: "POST /v1/sites/:siteId/report"
      roles: regulator, admin
      status: 201
      effects: store.fetch, store.find, files.put, auth.actor
      errors: Unauthorized, Forbidden, NotFound
      post: result.siteId != null
      on error Unauthorized: siteId != null
      on error Forbidden: siteId != null
      on error NotFound: siteId != null
    }

    auth op reportCsv(siteId: string) -> bytes {
      route: "GET /v1/sites/:siteId/report.csv"
      roles: regulator, admin
      file: "text/csv", "report.csv"
      effects: store.fetch, files.getBytes, auth.actor
      errors: Unauthorized, Forbidden, NotFound
      post: result != null
      on error Unauthorized: siteId != null
      on error Forbidden: siteId != null
      on error NotFound: siteId != null
    }

    auth op board() -> Board {
      route: "GET /v1/board"
      roles: admin
      status: 200
      effects: store.count, store.aggregate, analytics.select, auth.actor
      errors: Unauthorized, Forbidden
      post: result.manifests >= 0
      on error Unauthorized: result != null
      on error Forbidden: result != null
    }

    // Monitor issued the disposal ticket; Node fences the manifest, records
    // the Disposal row, updates site counters and mails the hauler.
    job finalizeManifest(manifestId: string, siteId: string, siteCode: string,
                         carrierId: string, carrierEmail: string,
                         carrierCode: string, reference: string,
                         wasteClass: string, weightKg: int, acceptedKg: int,
                         rejectedKg: int, state: string, reason: string,
                         ticketNo: string, gate: string, levyCents: int,
                         feeCents: int, checkedKey: string, ticketKey: string,
                         csvKey: string) {
      on: events.ticket_ready
      retry: 3
      effects: store.fetch, store.find, store.insert, store.update,
              store.updateWhere, mail.send
      errors: none
    }
  }
}

// Reads the site and manifest snapshots from S3, checks the waste class
// against the hauler licence and the site permit, enforces the daily site
// weight quota in Redis KV and writes checked/<manifestId>.json for Monitor.
service Inspector : http {
  language: go
  uses events: queue
  uses files: blob
  uses cache: kv

  effects {
    allow cache.get, cache.set, cache.counter, files.get, files.put,
          events.publish
  }

  contract {
    public op ping() -> { ok: bool } {
      route: "GET /v1/ping"
      status: 200
      errors: none
      post: result.ok
    }

    job checkManifest(manifestId: string, siteId: string, manifestKey: string) {
      on: events.manifest_submitted
      retry: 3
      effects: cache.get, cache.set, cache.counter, files.get, files.put,
               events.publish
      errors: none
    }
  }
}

// Turns the inspector decision into a disposal ticket: calls LandfillGate for
// accepted weight, computes the tariff plus the eco levy, writes ticket JSON
// and CSV to S3, appends EcoMetric to ClickHouse and publishes ticket_ready.
service Monitor : http {
  language: python
  uses events: queue
  uses files: blob
  uses analytics: olap(orderBy: "recordedAt")

  effects {
    allow events.publish, files.get, files.put, analytics.append,
          LandfillGate.issueTicket
  }

  contract {
    public op ping() -> { ok: bool } {
      route: "GET /v1/ping"
      status: 200
      errors: none
      post: result.ok
    }

    job monitorManifest(manifestId: string, siteId: string, checkedKey: string) {
      on: events.manifest_checked
      retry: 3
      effects: events.publish, files.get, files.put, analytics.append,
               LandfillGate.issueTicket
      errors: none
    }
  }
}

environment dev {
  bind store -> postgres(host: "db", port: 5432)
  bind cache -> redis(host: "queue", port: 6379)
  bind events -> redis(host: "queue", port: 6379)
  bind files -> s3(host: "s3", port: 9000)
  bind analytics -> clickhouse(host: "olap", port: 8123)
  bind mail -> mailpit
  bind auth -> keycloak(host: "idp", import: "realm.json")
  bind uuid -> local
  bind LandfillGate -> endpoint(url: "http://localhost:9095")
  deploy docker
}

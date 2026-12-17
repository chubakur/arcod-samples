module airport_slot_coordinator @0.1.0 {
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

// Airport slot coordinator for an IATA-style season. Airlines register with
// historic slot rights, the coordinator opens a season for an airport with a
// per-hour runway capacity and night curfew, and airlines submit recurring
// slot requests. Node Api is the door and the only SQL writer: it snapshots
// the season and each request to S3 and publishes slot_requested. Go Capacity
// reads both snapshots, rejects curfew hours, claims runway units atomically
// in Redis KV and writes checked/<requestId>.json. Python Clearing calls the
// external SlotATC service for accepted slots, computes priority and fees,
// writes allocation JSON/CSV to S3, appends a SlotMetric to ClickHouse and
// publishes allocation_ready. A Node job fences the request, records the
// Allocation row, updates season counters and mails the airline. The
// coordinator publishes the season schedule CSV from S3.
//
//   Api (Node)       HTTP door, SQL state, S3 snapshots/CSV, mail.
//   Capacity (Go)    consumer on slot_requested: curfew + KV slot claims.
//   Clearing (Py)    consumer on request_checked: SlotATC confirm, fee,
//                    allocation JSON/CSV, ClickHouse SlotMetric.
//   Api job          consumer on allocation_ready: fence, Allocation, season
//                    counters, decision mail.
//
// External systems: PostgreSQL, Redis (cache + queue), MinIO/S3, Keycloak,
// Mailpit, ClickHouse and the SlotATC HTTP mock. Seven. Three languages,
// three consumers.

error Unauthorized status 401
error Forbidden status 403
error NotFound status 404
error Invalid status 400
error Conflict status 409

type Airline = {
  id: string,
  code: string,
  name: string,
  email: email,
  historySlots: int,
  createdAt: datetime,
  updatedAt: datetime
}

type Airport = {
  id: string,
  code: string,
  name: string,
  capacityPerHour: int,
  curfewStart: int,
  curfewEnd: int,
  createdAt: datetime
}

type Season = {
  id: string,
  airportId: string,
  airportCode: string,
  code: string,
  startDate: string,
  endDate: string,
  capacityPerHour: int,
  curfewStart: int,
  curfewEnd: int,
  state: string,
  requests: int,
  grantedSlots: int,
  waitlisted: int,
  rejected: int,
  createdAt: datetime,
  updatedAt: datetime
}

type SlotRequest = {
  id: string,
  seasonId: string,
  airportId: string,
  airportCode: string,
  airlineId: string,
  airlineEmail: email,
  airlineCode: string,
  flightNumber: string,
  hour: int,
  requestedSlots: int,
  priority: string,
  state: string,
  grantedSlots: int,
  allocationStatus: string,
  reason: string,
  runway: string,
  slotCode: string,
  chargeCents: int,
  checkedKey: string,
  allocationKey: string,
  csvKey: string,
  createdAt: datetime,
  updatedAt: datetime
}

type Allocation = {
  id: string,
  requestId: string,
  seasonId: string,
  airportId: string,
  airportCode: string,
  airlineId: string,
  airlineEmail: email,
  airlineCode: string,
  flightNumber: string,
  hour: int,
  requestedSlots: int,
  grantedSlots: int,
  allocationStatus: string,
  priority: string,
  reason: string,
  runway: string,
  slotCode: string,
  chargeCents: int,
  priorityScore: int,
  checkedKey: string,
  allocationKey: string,
  csvKey: string,
  createdAt: datetime
}

type SlotMetric = {
  id: string,
  requestId: string,
  seasonId: string,
  airportCode: string,
  airlineCode: string,
  flightNumber: string,
  hour: int,
  requestedSlots: int,
  grantedSlots: int,
  allocationStatus: string,
  priority: string,
  runway: string,
  slotCode: string,
  chargeCents: int,
  recordedAt: datetime
}

type RequestAck = {
  requestId: string,
  requestKey: string,
  hour: int,
  requestedSlots: int
}

type Board = {
  airlines: int,
  airports: int,
  seasons: int,
  requests: int,
  allocations: int,
  allocated: int,
  partial: int,
  waitlisted: int,
  rejected: int,
  grantedSlots: int,
  chargeCents: int,
  metrics: int
}

type ConfirmRequest = {
  airportCode: string,
  hour: int,
  slots: int
}

type Confirmation = {
  runway: string,
  confirmedSlots: int,
  slotCode: string,
  chargeCents: int
}

external service SlotATC : http {
  contract {
    op confirm(request: ConfirmRequest) -> Confirmation {
      route: "POST /v1/confirm"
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

  roles: airline, coordinator, admin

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
    unique Airline.code
    unique Airport.code
    unique Season.(airportId, code)
    unique SlotRequest.(seasonId, airlineId, flightNumber)
    unique Allocation.requestId
    index Season.airportId
    index SlotRequest.seasonId
    index SlotRequest.state
    index Allocation.seasonId
  }

  contract {
    public op ping() -> { ok: bool } {
      route: "GET /v1/ping"
      status: 200
      errors: none
      post: result.ok
    }

    auth op registerAirline(name: string, code: string,
                            historySlots: int) -> Airline {
      route: "POST /v1/airlines"
      roles: airline
      status: 201
      effects: store.fetch, store.find, store.insert, auth.actor
      errors: Unauthorized, Forbidden, Invalid, Conflict
      post: result.id != null
      on error Unauthorized: name != null
      on error Forbidden: name != null
      on error Invalid: name != null
      on error Conflict: name != null
    }

    auth op airline() -> Airline {
      route: "GET /v1/airline"
      roles: airline
      status: 200
      effects: store.fetch, auth.actor
      errors: Unauthorized, Forbidden, NotFound
      post: result.id != null
      on error Unauthorized: result != null
      on error Forbidden: result != null
      on error NotFound: result != null
    }

    auth op registerAirport(name: string, code: string, capacityPerHour: int,
                            curfewStart: int, curfewEnd: int) -> Airport {
      route: "POST /v1/airports"
      roles: coordinator, admin
      status: 201
      effects: store.find, store.insert, auth.actor, uuid.new
      errors: Unauthorized, Forbidden, Invalid, Conflict
      post: result.id != null
      on error Unauthorized: name != null
      on error Forbidden: name != null
      on error Invalid: name != null
      on error Conflict: name != null
    }

    auth op airports() -> list<Airport> {
      route: "GET /v1/airports"
      roles: airline, coordinator, admin
      status: 200
      effects: store.find, auth.actor
      errors: Unauthorized, Forbidden
      post: result != null
      on error Unauthorized: result != null
      on error Forbidden: result != null
    }

    auth op createSeason(airportId: string, code: string, startDate: string,
                         endDate: string) -> Season {
      route: "POST /v1/seasons"
      roles: coordinator, admin
      status: 201
      effects: store.fetch, store.find, store.insert, files.put, auth.actor,
              uuid.new
      errors: Unauthorized, Forbidden, NotFound, Invalid, Conflict
      post: result.id != null
      on error Unauthorized: airportId != null
      on error Forbidden: airportId != null
      on error NotFound: airportId != null
      on error Invalid: airportId != null
      on error Conflict: airportId != null
    }

    auth op season(seasonId: string) -> Season {
      route: "GET /v1/seasons/:seasonId"
      roles: airline, coordinator, admin
      status: 200
      effects: store.fetch, auth.actor
      errors: Unauthorized, Forbidden, NotFound
      post: result.id != null
      on error Unauthorized: seasonId != null
      on error Forbidden: seasonId != null
      on error NotFound: seasonId != null
    }

    auth op seasons() -> list<Season> {
      route: "GET /v1/seasons"
      roles: airline, coordinator, admin
      status: 200
      effects: store.find, auth.actor
      errors: Unauthorized, Forbidden
      post: result != null
      on error Unauthorized: result != null
      on error Forbidden: result != null
    }

    auth op submitRequest(seasonId: string, flightNumber: string, hour: int,
                          requestedSlots: int) -> RequestAck {
      route: "POST /v1/seasons/:seasonId/requests"
      roles: airline
      status: 201
      effects: store.fetch, store.insert, cache.claim, files.put,
              events.publish, auth.actor, uuid.new
      errors: Unauthorized, Forbidden, NotFound, Invalid, Conflict
      post: result.requestId != null
      on error Unauthorized: flightNumber != null
      on error Forbidden: flightNumber != null
      on error NotFound: flightNumber != null
      on error Invalid: flightNumber != null
      on error Conflict: flightNumber != null
    }

    auth op request(requestId: string) -> SlotRequest {
      route: "GET /v1/requests/:requestId"
      roles: airline, coordinator, admin
      status: 200
      effects: store.fetch, auth.actor
      errors: Unauthorized, Forbidden, NotFound
      post: result.id != null
      on error Unauthorized: requestId != null
      on error Forbidden: requestId != null
      on error NotFound: requestId != null
    }

    auth op requestCsv(requestId: string) -> bytes {
      route: "GET /v1/requests/:requestId/allocation.csv"
      roles: airline, coordinator, admin
      file: "text/csv", "allocation.csv"
      effects: store.fetch, files.getBytes, auth.actor
      errors: Unauthorized, Forbidden, NotFound
      post: result != null
      on error Unauthorized: requestId != null
      on error Forbidden: requestId != null
      on error NotFound: requestId != null
    }

    auth op publishSeason(seasonId: string) -> Season {
      route: "POST /v1/seasons/:seasonId/publish"
      roles: coordinator, admin
      status: 201
      effects: store.fetch, store.find, store.updateWhere, files.put, auth.actor
      errors: Unauthorized, Forbidden, NotFound, Conflict
      post: result.id != null
      on error Unauthorized: seasonId != null
      on error Forbidden: seasonId != null
      on error NotFound: seasonId != null
      on error Conflict: seasonId != null
    }

    auth op scheduleCsv(seasonId: string) -> bytes {
      route: "GET /v1/seasons/:seasonId/schedule.csv"
      roles: airline, coordinator, admin
      file: "text/csv", "schedule.csv"
      effects: store.fetch, files.getBytes, auth.actor
      errors: Unauthorized, Forbidden, NotFound
      post: result != null
      on error Unauthorized: seasonId != null
      on error Forbidden: seasonId != null
      on error NotFound: seasonId != null
    }

    auth op board() -> Board {
      route: "GET /v1/board"
      roles: admin
      status: 200
      effects: store.count, store.aggregate, analytics.select, auth.actor
      errors: Unauthorized, Forbidden
      post: result.requests >= 0
      on error Unauthorized: result != null
      on error Forbidden: result != null
    }

    // Clearing produced the allocation; Node fences the request, records the
    // Allocation row, updates season counters and mails the airline.
    job postAllocation(requestId: string, seasonId: string, airportId: string,
                       airportCode: string, airlineId: string,
                       airlineEmail: string, airlineCode: string,
                       flightNumber: string, hour: int, requestedSlots: int,
                       grantedSlots: int, allocationStatus: string,
                       priority: string, reason: string, runway: string,
                       slotCode: string, chargeCents: int,
                       priorityScore: int, checkedKey: string,
                       allocationKey: string, csvKey: string) {
      on: events.allocation_ready
      retry: 3
      effects: store.fetch, store.find, store.insert, store.update,
              store.updateWhere, mail.send
      errors: none
    }
  }
}

// Reads the season snapshot and the request snapshot from S3, rejects hours in
// the night curfew, claims runway units atomically in Redis KV and writes
// checked/<requestId>.json for the Python clearing consumer.
service Capacity : http {
  language: go
  uses events: queue
  uses files: blob
  uses cache: kv

  effects {
    allow cache.counter, files.get, files.put, events.publish
  }

  contract {
    public op ping() -> { ok: bool } {
      route: "GET /v1/ping"
      status: 200
      errors: none
      post: result.ok
    }

    job checkRequest(requestId: string, seasonId: string, requestKey: string) {
      on: events.slot_requested
      retry: 3
      effects: cache.counter, files.get, files.put, events.publish
      errors: none
    }
  }
}

// Turns the capacity check into an allocation: calls SlotATC for accepted
// slots, computes the priority score and fee, writes allocation JSON and CSV
// to S3, appends SlotMetric to ClickHouse and publishes allocation_ready.
service Clearing : http {
  language: python
  uses events: queue
  uses files: blob
  uses analytics: olap(orderBy: "recordedAt")

  effects {
    allow events.publish, files.get, files.put, analytics.append,
          SlotATC.confirm
  }

  contract {
    public op ping() -> { ok: bool } {
      route: "GET /v1/ping"
      status: 200
      errors: none
      post: result.ok
    }

    job allocate(requestId: string, seasonId: string, airportId: string,
                 airportCode: string, airlineId: string,
                 airlineEmail: string, airlineCode: string,
                 flightNumber: string, hour: int, requestedSlots: int,
                 grantedSlots: int, decision: string, reason: string,
                 priority: string, checkedKey: string) {
      on: events.request_checked
      retry: 3
      effects: events.publish, files.get, files.put, analytics.append,
               SlotATC.confirm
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
  bind SlotATC -> endpoint(url: "http://localhost:9094")
  deploy docker
}

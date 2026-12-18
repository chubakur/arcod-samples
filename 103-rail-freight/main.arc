module rail_freight @0.1.0 {
  meta {
    owner: "@genry"
    status: draft
    since: "2026-12-18"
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

// Rail freight dispatch. Admins publish routes with their wagon type, wagon
// count and axle load limits and register the wagon fleet. Shippers request
// wagons for a route, cargo, date and weight. Node Api is the door and sole
// SQL writer: it validates the request, snapshots the request, route and
// fleet to S3 and publishes wagon_requested. Go Allocator re-checks the route
// limits, claims free wagons in Redis KV and publishes wagons_allocated.
// Python CarrierDesk asks the external RailCarrier for the per-wagon tariff
// and surcharge, computes freight, surcharge and VAT, writes the waybill CSV
// and ShipmentMetric in ClickHouse and publishes freight_priced. A Node job
// finalizes the request: fences pending -> invoiced/rejected, records the
// Invoice row, increments the route and wagon counters and mails the shipper.
//
//   Api (Node)          HTTP door, SQL state, S3 snapshots, mail.
//   Allocator (Go)      consumer on wagon_requested: route limits, fleet
//                       capacity, KV wagon claims, allocation snapshot.
//   CarrierDesk (Py)    consumer on wagons_allocated: RailCarrier tariff,
//                       freight/VAT, waybill CSV, OLAP metric.
//   Api job             issueInvoice: fence, Invoice row, counters, mail.
//
// External systems: MySQL, Redis (cache + queue), MinIO/S3, Keycloak,
// Mailpit, ClickHouse and the RailCarrier HTTP mock. Seven. Three languages,
// two consumers.

error Unauthorized status 401
error Forbidden status 403
error NotFound status 404
error Invalid status 400
error Conflict status 409

type Route = {
  id: string,
  code: string,
  originStation: string,
  destinationStation: string,
  distanceKm: int,
  allowedWagonType: string,
  maxWagons: int,
  maxTonsPerWagon: int,
  active: bool,
  requests: int,
  invoiced: int,
  shippedTons: int,
  billedCents: int,
  createdAt: datetime,
  updatedAt: datetime
}

type Wagon = {
  id: string,
  wagonNo: string,
  wagonType: string,
  capacityTons: int,
  active: bool,
  trips: int,
  createdAt: datetime
}

type FreightRequest = {
  id: string,
  number: string,
  shipperEmail: email,
  shipperName: string,
  cargo: string,
  routeCode: string,
  wagonType: string,
  wagons: int,
  weightTons: int,
  requestedDate: string,
  originStation: string,
  destinationStation: string,
  distanceKm: int,
  state: string,
  reason: string,
  allocationKey: string,
  pricingKey: string,
  waybillCsvKey: string,
  waybillNo: string,
  rateNo: string,
  wagonSummary: string,
  freightCents: int,
  surchargeCents: int,
  vatCents: int,
  totalCents: int,
  decidedAt: string,
  createdAt: datetime,
  updatedAt: datetime
}

type FreightAck = {
  requestId: string,
  number: string,
  routeCode: string,
  state: string
}

type Invoice = {
  id: string,
  requestId: string,
  number: string,
  shipperEmail: email,
  routeCode: string,
  wagonType: string,
  wagons: int,
  weightTons: int,
  freightCents: int,
  surchargeCents: int,
  vatCents: int,
  totalCents: int,
  waybillNo: string,
  rateNo: string,
  csvKey: string,
  createdAt: datetime
}

type ShipmentMetric = {
  id: string,
  requestId: string,
  routeCode: string,
  wagonType: string,
  wagons: int,
  weightTons: int,
  distanceKm: int,
  tonsKm: int,
  freightCents: int,
  surchargeCents: int,
  vatCents: int,
  totalCents: int,
  state: string,
  recordedAt: datetime
}

type Board = {
  routes: int,
  activeRoutes: int,
  wagons: int,
  activeWagons: int,
  requests: int,
  invoiced: int,
  rejected: int,
  invoices: int,
  freightCents: int,
  surchargeCents: int,
  vatCents: int,
  totalCents: int,
  metrics: int,
  invoicedMetrics: int
}

type TariffRequest = {
  routeCode: string,
  distanceKm: int,
  wagons: int,
  weightTons: int,
  wagonType: string,
  cargo: string
}

type TariffReply = {
  perWagonCents: int,
  surchargeBps: int,
  rateNo: string
}

external service RailCarrier : http {
  contract {
    op tariff(request: TariffRequest) -> TariffReply {
      route: "POST /v1/tariff"
    }
  }
}

service Api : http {
  uses store: sql
  uses events: queue
  uses files: blob
  uses analytics: olap(orderBy: "recordedAt", ttl: 365d)
  uses mail: mail
  uses auth: identity
  uses uuid: ids

  roles: shipper, admin

  effects {
    allow store.insert, store.fetch, store.find, store.update, store.updateWhere,
          store.count, store.aggregate,
          events.publish,
          files.put, files.get, files.getBytes,
          analytics.select,
          mail.send,
          auth.actor,
          uuid.new
    deny net, fs, exec
  }

  rules {
    unique Route.code
    unique Wagon.wagonNo
    unique FreightRequest.number
    unique Invoice.requestId
  }

  contract {
    public op ping() -> { ok: bool } {
      route: "GET /v1/ping"
      status: 200
      errors: none
      post: result.ok
    }

    auth op registerRoute(code: string, originStation: string,
                          destinationStation: string, distanceKm: int,
                          allowedWagonType: string, maxWagons: int,
                          maxTonsPerWagon: int) -> Route {
      route: "POST /v1/routes"
      roles: admin
      status: 201
      effects: store.find, store.insert, files.put, auth.actor, uuid.new
      errors: Unauthorized, Forbidden, Invalid, Conflict
      post: result.id != null
      on error Unauthorized: code != null
      on error Forbidden: code != null
      on error Invalid: code != null
      on error Conflict: code != null
    }

    auth op retireRoute(routeId: string) -> Route {
      route: "POST /v1/routes/:routeId/retire"
      roles: admin
      status: 200
      effects: store.fetch, store.updateWhere, files.put, auth.actor
      errors: Unauthorized, Forbidden, NotFound, Conflict
      post: result.active == false
      on error Unauthorized: routeId != null
      on error Forbidden: routeId != null
      on error NotFound: routeId != null
      on error Conflict: routeId != null
    }

    auth op registerWagon(wagonNo: string, wagonType: string,
                          capacityTons: int) -> Wagon {
      route: "POST /v1/wagons"
      roles: admin
      status: 201
      effects: store.find, store.insert, files.put, auth.actor, uuid.new
      errors: Unauthorized, Forbidden, Invalid, Conflict
      post: result.id != null
      on error Unauthorized: wagonNo != null
      on error Forbidden: wagonNo != null
      on error Invalid: wagonNo != null
      on error Conflict: wagonNo != null
    }

    auth op routes() -> list<Route> {
      route: "GET /v1/routes"
      roles: shipper, admin
      status: 200
      effects: store.find, auth.actor
      errors: Unauthorized, Forbidden
      post: result != null
      on error Unauthorized: result != null
      on error Forbidden: result != null
    }

    auth op route(code: string) -> Route {
      route: "GET /v1/routes/:code"
      roles: shipper, admin
      status: 200
      effects: store.find, auth.actor
      errors: Unauthorized, Forbidden, NotFound
      post: result.id != null
      on error Unauthorized: code != null
      on error Forbidden: code != null
      on error NotFound: code != null
    }

    auth op wagons() -> list<Wagon> {
      route: "GET /v1/wagons"
      roles: shipper, admin
      status: 200
      effects: store.find, auth.actor
      errors: Unauthorized, Forbidden
      post: result != null
      on error Unauthorized: result != null
      on error Forbidden: result != null
    }

    auth op requestFreight(number: string, shipperEmail: string,
                           shipperName: string, cargo: string,
                           routeCode: string, wagonType: string,
                           wagons: int, weightTons: int,
                           requestedDate: string) -> FreightAck {
      route: "POST /v1/freight"
      roles: shipper
      status: 201
      effects: store.find, store.insert, store.updateWhere, files.put,
              events.publish, auth.actor, uuid.new
      errors: Unauthorized, Forbidden, Invalid, Conflict
      post: result.requestId != null
      on error Unauthorized: number != null
      on error Forbidden: number != null
      on error Invalid: number != null
      on error Conflict: number != null
    }

    auth op freight(requestId: string) -> FreightRequest {
      route: "GET /v1/freight/:requestId"
      roles: shipper, admin
      status: 200
      effects: store.fetch, auth.actor
      errors: Unauthorized, Forbidden, NotFound
      post: result.id != null
      on error Unauthorized: requestId != null
      on error Forbidden: requestId != null
      on error NotFound: requestId != null
    }

    auth op freightWaybillCsv(requestId: string) -> bytes {
      route: "GET /v1/freight/:requestId/waybill.csv"
      roles: shipper, admin
      file: "text/csv", "waybill.csv"
      effects: store.fetch, files.getBytes, auth.actor
      errors: Unauthorized, Forbidden, NotFound
      post: result != null
      on error Unauthorized: requestId != null
      on error Forbidden: requestId != null
      on error NotFound: requestId != null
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

    // CarrierDesk priced the allocation; Node fences it, records the Invoice
    // row, increments the route and wagon counters and mails the shipper.
    job issueInvoice(requestId: string, pricingKey: string, state: string,
                     reason: string) {
      on: events.freight_priced
      retry: 3
      effects: store.fetch, store.find, store.insert, store.updateWhere,
              files.get, mail.send
      errors: none
    }
  }
}

// Reads the freight request, route and fleet snapshots from S3, checks the
// route limits, claims the requested number of free wagons in Redis KV and
// writes allocations/<requestId>.json.
service Allocator : http {
  language: go
  uses events: queue
  uses files: blob
  uses cache: kv

  effects {
    allow cache.claim, cache.release, files.get, files.put, events.publish
  }

  contract {
    public op ping() -> { ok: bool } {
      route: "GET /v1/ping"
      status: 200
      errors: none
      post: result.ok
    }

    job allocateWagons(requestId: string, requestKey: string,
                       routeCode: string) {
      on: events.wagon_requested
      retry: 3
      effects: cache.claim, cache.release, files.get, files.put, events.publish
      errors: none
    }
  }
}

// Prices an allocated shipment: asks the external RailCarrier for the
// per-wagon tariff and surcharge, computes freight, surcharge and VAT, writes
// the waybill CSV and ShipmentMetric in ClickHouse, publishes freight_priced.
service CarrierDesk : http {
  language: python
  uses events: queue
  uses files: blob
  uses analytics: olap(orderBy: "recordedAt")

  effects {
    allow events.publish, files.get, files.put, analytics.append,
          RailCarrier.tariff
  }

  contract {
    public op ping() -> { ok: bool } {
      route: "GET /v1/ping"
      status: 200
      errors: none
      post: result.ok
    }

    job priceShipment(requestId: string, allocationKey: string) {
      on: events.wagons_allocated
      retry: 3
      effects: events.publish, files.get, files.put, analytics.append,
               RailCarrier.tariff
      errors: none
    }
  }
}

environment dev {
  bind store -> mysql(host: "db", port: 3306)
  bind cache -> redis(host: "queue", port: 6379)
  bind events -> redis(host: "queue", port: 6379)
  bind files -> s3(host: "s3", port: 9000)
  bind analytics -> clickhouse(host: "olap", port: 8123)
  bind mail -> mailpit
  bind auth -> keycloak(host: "idp", import: "realm.json")
  bind uuid -> local
  bind RailCarrier -> endpoint(url: "http://localhost:9099")
  deploy docker
}

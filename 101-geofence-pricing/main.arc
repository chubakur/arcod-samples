module geofence_pricing @0.1.0 {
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

// Geofence delivery pricing: a dispatcher defines service zones as polygons
// (MySQL 8 geometry with ST_Contains/ST_Intersects), takes parcel orders with
// pickup and dropoff WKT points and the measured route distance. Node Api is
// the door and the only SQL writer: it resolves both points through the
// geometry predicate, snapshots zones and orders to S3 and publishes
// order_placed. Go Planner reads the snapshots, re-checks points against the
// zone polygons, claims the order in Redis KV, rejects orders outside the
// weight or distance limit and publishes order_planned. Python Pricer asks the
// external RouteDesk service for the fuel index and toll, computes the tariff
// (base, distance with weight factor, fuel, express surge, tax), writes the
// invoice CSV and OrderMetric in ClickHouse and publishes order_priced. A Node
// job finalizes the order: fences pending -> priced/rejected, records the
// Invoice row, increments the zone counters and mails the customer.
//
//   Api (Node)      HTTP door, SQL state, geometry queries, S3 snapshots, mail.
//   Planner (Go)    consumer on order_placed: zone manifest and polygon check,
//                   weight/km limits, KV claim.
//   Pricer (Py)     consumer on order_planned: RouteDesk quote, tariff, CSV,
//                   OLAP metric.
//   Api job         finalizeOrder: fence, Invoice row, zone counters, mail.
//
// External systems: MySQL, Redis (cache + queue), MinIO/S3, Keycloak,
// Mailpit, ClickHouse and the RouteDesk HTTP mock. Seven. Three languages,
// two consumers.

error Unauthorized status 401
error Forbidden status 403
error NotFound status 404
error Invalid status 400
error Conflict status 409

type Zone = {
  id: string,
  code: string,
  name: string,
  boundary: geometry,
  baseCents: int,
  perKmCents: int,
  surgePermille: int,
  taxPermille: int,
  maxKm: int,
  active: bool,
  orders: int,
  revenueCents: int,
  taxCents: int,
  createdAt: datetime,
  updatedAt: datetime
}

type Order = {
  id: string,
  number: string,
  customerEmail: email,
  pickup: geometry,
  dropoff: geometry,
  pickupZone: string,
  dropoffZone: string,
  distanceKm: int,
  weightKg: int,
  express: bool,
  state: string,
  reason: string,
  planKey: string,
  pricingKey: string,
  invoiceCsvKey: string,
  quoteNo: string,
  baseCents: int,
  distanceCents: int,
  fuelCents: int,
  surgeCents: int,
  tollCents: int,
  taxCents: int,
  totalCents: int,
  pricedAt: string,
  createdAt: datetime,
  updatedAt: datetime
}

type OrderAck = {
  orderId: string,
  number: string,
  pickupZone: string,
  dropoffZone: string,
  state: string
}

type Invoice = {
  id: string,
  orderId: string,
  number: string,
  customerEmail: email,
  zoneCode: string,
  pickupZone: string,
  dropoffZone: string,
  distanceKm: int,
  baseCents: int,
  distanceCents: int,
  fuelCents: int,
  surgeCents: int,
  tollCents: int,
  taxCents: int,
  totalCents: int,
  quoteNo: string,
  csvKey: string,
  createdAt: datetime
}

type OrderMetric = {
  id: string,
  orderId: string,
  zoneCode: string,
  pickupZone: string,
  dropoffZone: string,
  distanceKm: int,
  weightKg: int,
  totalCents: int,
  taxCents: int,
  state: string,
  recordedAt: datetime
}

type Board = {
  zones: int,
  activeZones: int,
  orders: int,
  priced: int,
  rejected: int,
  invoices: int,
  distanceKm: int,
  revenueCents: int,
  taxCents: int,
  metrics: int,
  pricedMetrics: int
}

type QuoteRequest = {
  originZone: string,
  destZone: string,
  distanceKm: int,
  weightKg: int,
  express: bool
}

type QuoteReply = {
  fuelPermille: int,
  tollCents: int,
  quoteNo: string
}

external service RouteDesk : http {
  contract {
    op quote(request: QuoteRequest) -> QuoteReply {
      route: "POST /v1/quote"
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

  roles: dispatcher, admin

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
    unique Zone.code
    unique Order.number
    unique Invoice.orderId
  }

  contract {
    public op ping() -> { ok: bool } {
      route: "GET /v1/ping"
      status: 200
      errors: none
      post: result.ok
    }

    auth op registerZone(code: string, name: string, boundary: geometry,
                         baseCents: int, perKmCents: int, surgePermille: int,
                         taxPermille: int, maxKm: int) -> Zone {
      route: "POST /v1/zones"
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

    auth op zones() -> list<Zone> {
      route: "GET /v1/zones"
      roles: dispatcher, admin
      status: 200
      effects: store.find, auth.actor
      errors: Unauthorized, Forbidden
      post: result != null
      on error Unauthorized: result != null
      on error Forbidden: result != null
    }

    auth op zone(code: string) -> Zone {
      route: "GET /v1/zones/:code"
      roles: dispatcher, admin
      status: 200
      effects: store.find, auth.actor
      errors: Unauthorized, Forbidden, NotFound
      post: result.id != null
      on error Unauthorized: code != null
      on error Forbidden: code != null
      on error NotFound: code != null
    }

    auth op closeZone(zoneId: string) -> Zone {
      route: "POST /v1/zones/:zoneId/close"
      roles: admin
      status: 200
      effects: store.fetch, store.update, files.put, auth.actor
      errors: Unauthorized, Forbidden, NotFound, Conflict
      post: result.active == false
      on error Unauthorized: zoneId != null
      on error Forbidden: zoneId != null
      on error NotFound: zoneId != null
      on error Conflict: zoneId != null
    }

    auth op createOrder(number: string, customerEmail: string,
                        pickup: geometry, dropoff: geometry,
                        distanceKm: int, weightKg: int, express: bool) -> OrderAck {
      route: "POST /v1/orders"
      roles: dispatcher
      status: 201
      effects: store.find, store.insert, files.put, events.publish, auth.actor, uuid.new
      errors: Unauthorized, Forbidden, Invalid, Conflict
      post: result.orderId != null
      on error Unauthorized: number != null
      on error Forbidden: number != null
      on error Invalid: number != null
      on error Conflict: number != null
    }

    auth op order(orderId: string) -> Order {
      route: "GET /v1/orders/:orderId"
      roles: dispatcher, admin
      status: 200
      effects: store.fetch, auth.actor
      errors: Unauthorized, Forbidden, NotFound
      post: result.id != null
      on error Unauthorized: orderId != null
      on error Forbidden: orderId != null
      on error NotFound: orderId != null
    }

    auth op orderInvoiceCsv(orderId: string) -> bytes {
      route: "GET /v1/orders/:orderId/invoice.csv"
      roles: dispatcher, admin
      file: "text/csv", "invoice.csv"
      effects: store.fetch, files.getBytes, auth.actor
      errors: Unauthorized, Forbidden, NotFound
      post: result != null
      on error Unauthorized: orderId != null
      on error Forbidden: orderId != null
      on error NotFound: orderId != null
    }

    auth op board() -> Board {
      route: "GET /v1/board"
      roles: admin
      status: 200
      effects: store.count, store.aggregate, analytics.select, auth.actor
      errors: Unauthorized, Forbidden
      post: result.orders >= 0
      on error Unauthorized: result != null
      on error Forbidden: result != null
    }

    // Pricer approved or rejected the order; Node fences it, records the
    // Invoice row, updates the zone counters and mails the customer.
    job finalizeOrder(orderId: string, pricingKey: string, state: string,
                      reason: string) {
      on: events.order_priced
      retry: 3
      effects: store.fetch, store.find, store.insert, store.updateWhere,
              files.get, mail.send
      errors: none
    }
  }
}

// Reads the order and zone snapshots from S3, re-checks both points against
// the zone polygons, enforces the weight and distance limits, claims the order
// in Redis KV and writes plans/<orderId>.json for Pricer.
service Planner : http {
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

    job planOrder(orderId: string, orderKey: string) {
      on: events.order_placed
      retry: 3
      effects: cache.claim, cache.release, files.get, files.put, events.publish
      errors: none
    }
  }
}

// Prices the planned order: asks RouteDesk for the fuel index and toll,
// computes base, distance with the weight factor, fuel, express surge and tax,
// writes the invoice CSV and OrderMetric in ClickHouse, then publishes
// order_priced.
service Pricer : http {
  language: python
  uses events: queue
  uses files: blob
  uses analytics: olap(orderBy: "recordedAt")

  effects {
    allow events.publish, files.get, files.put, analytics.append,
          RouteDesk.quote
  }

  contract {
    public op ping() -> { ok: bool } {
      route: "GET /v1/ping"
      status: 200
      errors: none
      post: result.ok
    }

    job priceOrder(orderId: string, planKey: string) {
      on: events.order_planned
      retry: 3
      effects: events.publish, files.get, files.put, analytics.append,
               RouteDesk.quote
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
  bind RouteDesk -> endpoint(url: "http://localhost:9097")
  deploy docker
}

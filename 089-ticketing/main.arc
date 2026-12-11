module ticketing @0.1.0 {
  meta {
    owner: "@genry"
    status: draft
    since: "2026-12-11"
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

// A concert box office. A buyer holds one seat for five minutes in Redis, the
// cash desk charges the payment gateway and records the order in PostgreSQL,
// Python renders the ticket into S3, Node mails it to the buyer, and the Go
// turnstile admits the ticket exactly once and writes the entry to ClickHouse.
//
//   EventDesk (Node)   the door and the only SQL writer: events, seats,
//                      orders, tickets. It owns the seat hold in Redis and
//                      calls the payment gateway.
//   TicketMill (Python) consumer on ticket_issued: renders the ticket text
//                      into S3 and answers ticket_ready.
//   Turnstile (Go)     the gate: claims the ticket id in Redis (one entry),
//                      reads the object from S3 and appends to ClickHouse.
//
// External systems: PostgreSQL, Redis (queue + kv), MinIO/S3, Keycloak,
// Mailpit, ClickHouse and the payment gateway mock. Seven.

error Unauthorized status 401
error Forbidden status 403
error NotFound status 404
error Invalid status 400
error Conflict status 409
error Unavailable status 503
error PaymentDeclined status 402

type Event = {
  id: string,
  name: string,
  venue: string,
  startsAt: datetime,
  priceCents: int,
  seatCount: int,
  state: string,
  createdAt: datetime
}

type EventView = {
  id: string,
  name: string,
  venue: string,
  startsAt: datetime,
  priceCents: int,
  seatCount: int,
  state: string,
  createdAt: datetime
}

type Seat = {
  id: string,
  eventId: string,
  label: string,
  priceCents: int,
  state: string
}

type SeatView = {
  id: string,
  eventId: string,
  label: string,
  priceCents: int,
  state: string
}

type HoldView = {
  holdId: string,
  eventId: string,
  seatId: string,
  seatLabel: string,
  expiresAt: datetime
}

type Checkout = {
  orderId: string,
  ticketId: string,
  state: string,
  paymentRef: string,
  amountCents: int
}

type Order = {
  id: string,
  eventId: string,
  seatId: string,
  seatLabel: string,
  buyerEmail: email,
  amountCents: int,
  paymentRef: string,
  ticketId: string,
  ticketKey: string,
  state: string,
  createdAt: datetime
}

type OrderView = {
  id: string,
  eventId: string,
  seatId: string,
  seatLabel: string,
  buyerEmail: email,
  amountCents: int,
  paymentRef: string,
  ticketId: string,
  ticketKey: string,
  state: string,
  createdAt: datetime
}

type Ticket = {
  id: string,
  orderId: string,
  eventId: string,
  seatLabel: string,
  buyerEmail: email,
  ticketKey: string,
  state: string,
  createdAt: datetime
}

// The analytical row the Go turnstile writes: one admitted ticket.
type Admission = {
  id: string,
  ticketId: string,
  eventId: string,
  seatLabel: string,
  at: datetime
}

type ScanResult = {
  ok: bool,
  ticketId: string,
  eventId: string,
  seatLabel: string
}

type Board = {
  events: int,
  seats: int,
  sold: int,
  orders: int,
  ticketed: int,
  entries: int,
  revenueCents: int
}

// The acquirer this system does not own. A declined card is an answer, not an
// outage: the door maps it to a declared 402.
type ChargeReply = { approved: bool, paymentRef: string, reason: string }

external service PaymentGateway : http {
  contract {
    op charge(amountCents: int, methodToken: string, reference: string) -> ChargeReply {
      route: "POST /v1/charge"
    }
  }
}

service EventDesk : http {
  uses store: sql
  uses events: queue
  uses holds: kv(ttl: 300s)
  uses files: blob
  uses mail: mail
  uses auth: identity
  uses analytics: olap(orderBy: "at")
  uses uuid: ids

  roles: operator, buyer

  effects {
    allow store.insert, store.fetch, store.update, store.find, store.count,
          store.aggregate,
          events.publish, holds.get, holds.set, holds.claim, holds.release,
          files.getBytes, mail.send, auth.actor, analytics.select, uuid.new,
          PaymentGateway.charge
    deny net, fs, exec
  }

  rules {
    unique Event.name
    unique Seat.(eventId, label)
    index Seat.eventId
    index Order.eventId
    index Ticket.eventId
  }

  contract {
    public op ping() -> { ok: bool } {
      route: "GET /v1/ping"
      status: 200
      errors: none
      post: result.ok
    }

    // The operator opens a show; the seat rows are created with it in one
    // transaction, so a half-built hall cannot be sold.
    auth transactional op createEvent(name: string, venue: string, startsAt: datetime, priceCents: int, seatCount: int) -> EventView {
      route: "POST /v1/events"
      roles: operator
      status: 201
      effects: store.insert, auth.actor, uuid.new
      errors: Unauthorized, Forbidden, Invalid, Conflict
      post: result.id != null
      on error Unauthorized: name != null
      on error Forbidden: name != null
      on error Invalid: seatCount > 0
      on error Conflict: name != null
    }

    // The hall is public: a buyer reads the show and the seat labels.
    public op event(eventId: string) -> EventView {
      route: "GET /v1/events/:eventId"
      status: 200
      effects: store.fetch
      errors: NotFound
      post: result.id != null
      on error NotFound: eventId != null
    }

    public op seats(eventId: string) -> list<SeatView> {
      route: "GET /v1/events/:eventId/seats"
      status: 200
      effects: store.find
      errors: none
      post: result != null
    }

    // One hold per seat. The claim is the atomic SET NX; the record beside it
    // carries the hold id the checkout must present. A lost claim is a 409.
    auth op hold(eventId: string, seatId: string) -> HoldView {
      route: "POST /v1/holds"
      roles: buyer
      status: 201
      effects: store.fetch, holds.get, holds.set, holds.claim, auth.actor, uuid.new
      errors: Unauthorized, Forbidden, NotFound, Invalid, Conflict
      post: result.holdId != null
      on error Unauthorized: eventId != null
      on error Forbidden: eventId != null
      on error NotFound: eventId != null
      on error Invalid: seatId != null
      on error Conflict: seatId != null
    }

    // The cash desk: charge the gateway, then book the order and free the hold.
    // A declined card keeps the hold alive so the buyer can retry.
    auth op checkout(eventId: string, seatId: string, holdId: string, methodToken: string) -> Checkout {
      route: "POST /v1/orders"
      roles: buyer
      status: 201
      effects: store.fetch, store.insert, store.update, events.publish,
              holds.get, holds.release, auth.actor, uuid.new,
              PaymentGateway.charge
      errors: Unauthorized, Forbidden, NotFound, Invalid, Conflict, Unavailable, PaymentDeclined
      post: result.state != null
      on error Unauthorized: eventId != null
      on error Forbidden: eventId != null
      on error NotFound: eventId != null
      on error Invalid: holdId != null
      on error Conflict: seatId != null
      on error Unavailable: eventId != null
      on error PaymentDeclined: eventId != null
    }

    auth op order(orderId: string) -> OrderView {
      route: "GET /v1/orders/:orderId"
      roles: buyer, operator
      status: 200
      effects: store.fetch, auth.actor
      errors: Unauthorized, Forbidden, NotFound
      post: result.id != null
      on error Unauthorized: orderId != null
      on error Forbidden: orderId != null
      on error NotFound: orderId != null
    }

    // The ticket object Python wrote, served as a file to its buyer.
    auth op ticketFile(ticketId: string) -> bytes {
      route: "GET /v1/tickets/:ticketId/file"
      roles: buyer, operator
      file: "text/plain", "ticket.txt"
      effects: store.fetch, files.getBytes, auth.actor
      errors: Unauthorized, Forbidden, NotFound
      post: result != null
      on error Unauthorized: ticketId != null
      on error Forbidden: ticketId != null
      on error NotFound: ticketId != null
    }

    auth op board() -> Board {
      route: "GET /v1/board"
      roles: operator
      status: 200
      effects: store.count, store.aggregate, analytics.select, auth.actor
      errors: Unauthorized, Forbidden
      post: result.events >= 0
      on error Unauthorized: result != null
      on error Forbidden: result != null
    }

    // Python rendered the ticket; the desk records it and mails the buyer.
    job announceTicket(ticketId: string, orderId: string, ticketKey: string, seatLabel: string, buyerEmail: email) {
      on: events.ticket_ready
      retry: 3
      effects: store.fetch, store.update, store.insert, mail.send
      errors: none
    }
  }
}

// Python renders the ticket object. It owns no table: the text goes to S3 and
// the ready message goes back on the queue for the Node desk to record.
service TicketMill : http {
  language: python
  uses events: queue
  uses files: blob

  effects {
    allow events.publish, files.put
  }

  contract {
    public op ping() -> { ok: bool } {
      route: "GET /v1/ping"
      status: 200
      errors: none
      post: result.ok
    }

    job issueTicket(ticketId: string, orderId: string, ticketKey: string, eventId: string, eventName: string, seatLabel: string, buyerEmail: email, amountCents: int) {
      on: events.ticket_issued
      retry: 3
      effects: events.publish, files.put
      errors: none
    }
  }
}

// The turnstile is Go. It owns no table: one ticket id is claimed in Redis,
// one object is read from S3, one row goes to ClickHouse. A retry after a
// successful entry is a declared Conflict, not a second admittance.
service Turnstile : http {
  language: go
  uses holds: kv
  uses files: blob
  uses analytics: olap(orderBy: "at")

  effects {
    allow holds.claim, holds.release, files.get, analytics.append
  }

  contract {
    public op ping() -> { ok: bool } {
      route: "GET /v1/ping"
      status: 200
      errors: none
      post: result.ok
    }

    public op scan(ticketId: string, key: string) -> ScanResult {
      route: "POST /v1/tickets/:ticketId/scan"
      status: 200
      effects: holds.claim, holds.release, files.get, analytics.append
      errors: Invalid, NotFound, Conflict
      post: result.ok
      on error Invalid: ticketId != null
      on error NotFound: ticketId != null
      on error Conflict: ticketId != null
    }
  }
}

environment dev {
  bind store -> postgres(host: "db", port: 5432)
  bind events -> redis(host: "queue", port: 6379)
  bind holds -> redis(host: "queue", port: 6379)
  bind files -> s3(host: "s3", port: 9000)
  bind mail -> mailpit
  bind auth -> keycloak(host: "idp", import: "realm.json")
  bind analytics -> clickhouse(host: "olap", port: 8123)
  bind uuid -> local
  bind PaymentGateway -> endpoint(url: "http://localhost:9094")
  deploy docker
}

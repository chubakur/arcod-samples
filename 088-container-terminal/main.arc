module container_terminal @0.1.0 {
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

// A container terminal: a trucker books a gate window, the gate checks the
// truck in, Go places the box with a crane and records the move, Python
// screens the manifest against the customs gateway and prices the duty, Node
// books the invoice, mails the consignee and answers the operator board.
//
//   Gate (Node)     the door and the only SQL writer: containers, slots,
//                   invoices; the manifest is sealed into S3 and the invoice
//                   CSV is served back as a file.
//   Yard (Go)       consumer on gate_in: claims a crane in Redis, chooses the
//                   block by weight, appends the move to ClickHouse and
//                   answers yard_placed.
//   Customs (Python) consumer on customs_requested: reads the manifest from
//                   S3, calls the customs gateway, writes the duty CSV and
//                   answers customs_decided.
//
// External systems: PostgreSQL, Redis (queue + kv), MinIO/S3, Keycloak,
// Mailpit, ClickHouse and the customs gateway mock. Seven.

error Unauthorized
error Forbidden
error NotFound
error Invalid
error Conflict
error Unavailable

type Container = {
  id: string,
  code: string,
  size: int,
  weightKg: int,
  shipper: string,
  consigneeEmail: email,
  manifestKey: string,
  declaredValueCents: int,
  state: string,
  block: string,
  crane: string,
  customs: string,
  invoiceId: string,
  createdAt: datetime
}

type ContainerView = {
  id: string,
  code: string,
  size: int,
  weightKg: int,
  shipper: string,
  consigneeEmail: email,
  declaredValueCents: int,
  state: string,
  block: string,
  crane: string,
  customs: string,
  invoiceId: string,
  createdAt: datetime
}

type Slot = {
  id: string,
  containerId: string,
  day: string,
  hour: int,
  gate: string,
  truckPlate: string,
  state: string,
  createdAt: datetime
}

type SlotView = {
  id: string,
  containerId: string,
  day: string,
  hour: int,
  gate: string,
  truckPlate: string,
  state: string,
  createdAt: datetime
}

type SlotAck = { slotId: string, state: string }

type Invoice = {
  id: string,
  containerId: string,
  containerCode: string,
  dutyCents: int,
  handlingCents: int,
  totalCents: int,
  csvKey: string,
  reference: string,
  createdAt: datetime
}

type InvoiceView = {
  id: string,
  containerId: string,
  containerCode: string,
  dutyCents: int,
  handlingCents: int,
  totalCents: int,
  reference: string,
  createdAt: datetime
}

// The analytical row Go writes: one move, one crane, one block.
type YardMove = {
  id: string,
  containerId: string,
  block: string,
  crane: string,
  size: int,
  weightKg: int,
  occurredAt: datetime
}

type Board = {
  containers: int,
  inYard: int,
  cleared: int,
  moves: int,
  billedCents: int
}

// The customs desk. It answers a decision and the duty it computed; a hold
// carries no duty but still a reference.
type Decision = { released: bool, reference: string, dutyRateBp: int }

external service CustomsGateway : http {
  contract {
    op screen(code: string, shipper: string, valueCents: int) -> Decision {
      route: "POST /v1/screen"
    }
  }
}

service Gate : http {
  uses store: sql
  uses events: queue
  uses files: blob
  uses mail: mail
  uses auth: identity
  uses analytics: olap(orderBy: "occurredAt")
  uses uuid: ids

  roles: operator, trucker

  effects {
    allow store.insert, store.fetch, store.update, store.count,
          events.publish, files.put, files.getBytes,
          mail.send, auth.actor, analytics.select, uuid.new,
          CustomsGateway.screen
    deny net, fs, exec
  }

  rules {
    unique Container.code
    unique Slot.(day, hour, gate)
    index Slot.containerId
    index Invoice.containerId
  }

  contract {
    public op ping() -> { ok: bool } {
      route: "GET /v1/ping"
      status: 200
      errors: none
      post: result.ok
    }

    // The operator registers a box: the manifest travels in the body once and
    // is sealed into S3; the row keeps the key, never the document.
    auth op registerContainer(code: string, size: int, weightKg: int, shipper: string, consigneeEmail: email, declaredValueCents: int, manifest: string) -> ContainerView {
      route: "POST /v1/containers"
      roles: operator
      status: 201
      effects: store.insert, files.put, auth.actor, uuid.new
      errors: Unauthorized, Forbidden, Invalid, Conflict
      post: result.id != null
      on error Unauthorized: code != null
      on error Forbidden: code != null
      on error Invalid: size > 0
      on error Conflict: code != null
    }

    // A trucker books one gate window for one box.
    auth op bookSlot(containerId: string, day: string, hour: int, gate: string, truckPlate: string) -> SlotView {
      route: "POST /v1/slots"
      roles: trucker, operator
      status: 201
      effects: store.fetch, store.insert, uuid.new
      errors: Unauthorized, Forbidden, NotFound, Invalid, Conflict
      post: result.id != null
      on error Unauthorized: containerId != null
      on error Forbidden: containerId != null
      on error NotFound: containerId != null
      on error Invalid: hour >= 0
      on error Conflict: containerId != null
    }

    // The truck is at the gate: the slot closes and Go takes the box.
    auth op arrive(slotId: string) -> SlotAck {
      route: "POST /v1/slots/:slotId/arrive"
      roles: trucker, operator
      effects: store.fetch, store.update, store.insert, events.publish
      errors: Unauthorized, Forbidden, NotFound, Conflict
      post: result.state == "gate_in"
      on error Unauthorized: slotId != null
      on error Forbidden: slotId != null
      on error NotFound: slotId != null
      on error Conflict: slotId != null
    }

    // The operator files the declaration; Python screens it.
    auth op declareCustoms(containerId: string) -> { ok: bool } {
      route: "POST /v1/containers/:containerId/declare"
      roles: operator
      effects: store.fetch, store.update, events.publish, CustomsGateway.screen
      errors: Unauthorized, Forbidden, NotFound, Conflict, Unavailable
      post: result.ok
      on error Unauthorized: containerId != null
      on error Forbidden: containerId != null
      on error NotFound: containerId != null
      on error Conflict: containerId != null
      on error Unavailable: containerId != null
    }

    auth op container(containerId: string) -> ContainerView {
      route: "GET /v1/containers/:containerId"
      roles: operator, trucker
      status: 200
      effects: store.fetch, auth.actor
      errors: Unauthorized, Forbidden, NotFound
      post: result.id != null
      on error Unauthorized: containerId != null
      on error Forbidden: containerId != null
      on error NotFound: containerId != null
    }

    auth op invoice(invoiceId: string) -> InvoiceView {
      route: "GET /v1/invoices/:invoiceId"
      roles: operator, trucker
      status: 200
      effects: store.fetch
      errors: Unauthorized, Forbidden, NotFound
      post: result.id != null
      on error Unauthorized: invoiceId != null
      on error Forbidden: invoiceId != null
      on error NotFound: invoiceId != null
    }

    // The invoice file is the CSV Python wrote, served with its media type.
    auth op invoiceCsv(invoiceId: string) -> bytes {
      route: "GET /v1/invoices/:invoiceId/file"
      roles: operator, trucker
      file: "text/csv", "invoice.csv"
      effects: store.fetch, files.getBytes
      errors: Unauthorized, Forbidden, NotFound
      post: result != null
      on error Unauthorized: invoiceId != null
      on error Forbidden: invoiceId != null
      on error NotFound: invoiceId != null
    }

    auth op board() -> Board {
      route: "GET /v1/board"
      roles: operator
      status: 200
      effects: store.count, analytics.select, auth.actor
      errors: Unauthorized, Forbidden
      post: result.containers >= 0
      on error Unauthorized: result != null
      on error Forbidden: result != null
    }

    // Go placed the box: the row remembers the block and the crane.
    job applyPlacement(containerId: string, block: string, crane: string, slotId: string) {
      on: events.yard_placed
      retry: 3
      effects: store.fetch, store.update
      errors: none
    }

    // Python decided: a release books the invoice and mails the consignee.
    job applyCustoms(containerId: string, released: bool, reference: string, dutyCents: int, csvKey: string) {
      on: events.customs_decided
      retry: 3
      effects: store.fetch, store.update, store.insert, mail.send
      errors: none
    }
  }
}

// Go places the box: one crane per move, one block by weight, one ClickHouse
// row. No SQL — the door owns the tables.
service Yard : http {
  language: go
  uses events: queue
  uses cache: kv
  uses analytics: olap(orderBy: "occurredAt")

  effects {
    allow cache.claim, cache.release, analytics.append, events.publish
  }

  contract {
    public op ping() -> { ok: bool } {
      route: "GET /v1/ping"
      status: 200
      errors: none
      post: result.ok
    }

    job yardPlace(containerId: string, slotId: string, size: int, weightKg: int, gate: string) {
      on: events.gate_in
      retry: 3
      effects: cache.claim, cache.release, analytics.append, events.publish
      errors: none
    }
  }
}

// Python screens the manifest and prices the duty. It writes no SQL: the CSV
// goes to S3 and the decision goes back on the queue.
service Customs : http {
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

    job screen(containerId: string, code: string, manifestKey: string, shipper: string, declaredValueCents: int, released: bool, reference: string, dutyRateBp: int) {
      on: events.customs_requested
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
  bind CustomsGateway -> endpoint(url: "http://localhost:9093")
  deploy docker
}

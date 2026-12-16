module colocation_guard @0.1.0 {
  meta {
    owner: "@genry"
    status: draft
    since: "2026-12-16"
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

// Colocation power guard and overage billing. A customer rents racks in a
// hall under a power contract. Smart-PDU batches arrive as NDJSON in S3; the
// Go Metering consumer reads the contract snapshot and every reading, computes
// peak watts, energy, over-limit minutes and overage Wh, and writes a checked
// summary. The Python Settlement consumer asks the external UtilityMeter for
// the hall's tariff (io.remote in a Python job), computes severity and the
// overage charge, writes an assessment JSON and CSV to S3, appends a
// PowerMetric row to ClickHouse and publishes assessment_ready. Node Api is
// the door and the only SQL writer: it stores customers, halls, contracts,
// batches, assessments and invoices, fences each batch once, mails overage
// alerts and lets ops issue an invoice with a CSV file.
//
//   Api (Node)         HTTP door, SQL state, S3 snapshots/PDU/CSV, mail.
//   Metering (Go)      consumer on reading_batch: S3 NDJSON -> checked summary.
//   Settlement (Py)    consumer on meter_checked: tariff via io.remote,
//                      severity, charge, CSV, ClickHouse PowerMetric.
//   Api job            consumer on assessment_ready: Assessment row, contract
//                      state, alert mail.
//
// External systems: PostgreSQL, Redis (cache + queue), MinIO/S3, Keycloak,
// Mailpit, ClickHouse and the UtilityMeter HTTP mock. Seven. Three languages,
// three consumers.

error Unauthorized status 401
error Forbidden status 403
error NotFound status 404
error Invalid status 400
error Conflict status 409

type Customer = {
  id: string,
  name: string,
  email: email,
  createdAt: datetime,
  updatedAt: datetime
}

type Hall = {
  id: string,
  name: string,
  region: string,
  capacityKw: int,
  createdAt: datetime
}

type Contract = {
  id: string,
  hallId: string,
  hallName: string,
  region: string,
  customerId: string,
  customerEmail: email,
  code: string,
  racks: int,
  contractedKw: int,
  state: string,
  severity: string,
  peakWatts: int,
  totalEnergyWh: int,
  totalOverageWh: int,
  totalChargeCents: int,
  batches: int,
  createdAt: datetime,
  updatedAt: datetime
}

type Batch = {
  id: string,
  contractId: string,
  pduId: string,
  readings: int,
  peakWatts: int,
  energyWh: int,
  overageWh: int,
  overLimitMinutes: int,
  contractedKw: int,
  state: string,
  severity: string,
  chargeCents: int,
  summaryKey: string,
  csvKey: string,
  createdAt: datetime,
  updatedAt: datetime
}

type Assessment = {
  id: string,
  batchId: string,
  contractId: string,
  code: string,
  pduId: string,
  readings: int,
  peakWatts: int,
  energyWh: int,
  overageWh: int,
  overLimitMinutes: int,
  contractedKw: int,
  severity: string,
  chargeCents: int,
  tariffCentsPerKwh: int,
  reason: string,
  createdAt: datetime
}

type Invoice = {
  id: string,
  contractId: string,
  customerId: string,
  period: string,
  batches: int,
  energyWh: int,
  overageWh: int,
  chargeCents: int,
  csvKey: string,
  createdAt: datetime
}

type PowerMetric = {
  id: string,
  batchId: string,
  contractId: string,
  customerId: string,
  hallId: string,
  region: string,
  pduId: string,
  readings: int,
  peakWatts: int,
  energyWh: int,
  overageWh: int,
  overLimitMinutes: int,
  chargeCents: int,
  severity: string,
  recordedAt: datetime
}

type BatchAck = {
  batchId: string,
  batchKey: string,
  readings: int
}

type Board = {
  customers: int,
  halls: int,
  contracts: int,
  batches: int,
  assessments: int,
  invoices: int,
  overageWh: int,
  chargeCents: int,
  critical: int,
  major: int,
  minor: int,
  metrics: int
}

type Tariff = { centsPerKwh: int, escalationBp: int }

external service UtilityMeter : http {
  contract {
    op tariff(region: string) -> Tariff {
      route: "GET /v1/tariff/:region"
    }
  }
}

service Api : http {
  uses store: sql
  uses cache: kv(ttl: 604800s)
  uses events: queue
  uses files: blob
  uses analytics: olap(orderBy: "recordedAt", ttl: 365d)
  uses mail: mail
  uses auth: identity
  uses uuid: ids

  roles: customer, ops, admin

  effects {
    allow store.insert, store.fetch, store.find, store.update, store.updateWhere,
          store.count, store.aggregate,
          cache.get, cache.set,
          events.publish,
          files.put, files.getBytes,
          analytics.select,
          mail.send,
          auth.actor,
          uuid.new
    deny net, fs, exec
  }

  rules {
    unique Customer.email
    unique Contract.code
    unique Assessment.batchId
    unique Invoice.(contractId, period)
    index Contract.customerId
    index Contract.hallId
    index Batch.contractId
    index Batch.state
    index Assessment.contractId
  }

  contract {
    public op ping() -> { ok: bool } {
      route: "GET /v1/ping"
      status: 200
      errors: none
      post: result.ok
    }

    auth op registerCustomer(name: string) -> Customer {
      route: "POST /v1/customers"
      roles: customer
      status: 201
      effects: store.fetch, store.insert, auth.actor
      errors: Unauthorized, Forbidden, Invalid, Conflict
      post: result.id != null
      on error Unauthorized: name != null
      on error Forbidden: name != null
      on error Invalid: name != null
      on error Conflict: name != null
    }

    auth op customer() -> Customer {
      route: "GET /v1/customer"
      roles: customer
      status: 200
      effects: store.fetch, auth.actor
      errors: Unauthorized, Forbidden, NotFound
      post: result.id != null
      on error Unauthorized: result != null
      on error Forbidden: result != null
      on error NotFound: result != null
    }

    auth op registerHall(name: string, region: string,
                         capacityKw: int) -> Hall {
      route: "POST /v1/halls"
      roles: ops, admin
      status: 201
      effects: store.insert, auth.actor, uuid.new
      errors: Unauthorized, Forbidden, Invalid
      post: result.id != null
      on error Unauthorized: name != null
      on error Forbidden: name != null
      on error Invalid: name != null
    }

    auth op createContract(code: string, hallId: string, racks: int,
                           contractedKw: int) -> Contract {
      route: "POST /v1/contracts"
      roles: customer
      status: 201
      effects: store.fetch, store.find, store.aggregate, store.insert,
              files.put, auth.actor, uuid.new
      errors: Unauthorized, Forbidden, NotFound, Invalid, Conflict
      post: result.id != null
      on error Unauthorized: code != null
      on error Forbidden: code != null
      on error NotFound: code != null
      on error Invalid: code != null
      on error Conflict: code != null
    }

    auth op contract(contractId: string) -> Contract {
      route: "GET /v1/contracts/:contractId"
      roles: customer, ops, admin
      status: 200
      effects: store.fetch, auth.actor
      errors: Unauthorized, Forbidden, NotFound
      post: result.id != null
      on error Unauthorized: contractId != null
      on error Forbidden: contractId != null
      on error NotFound: contractId != null
    }

    auth op contracts() -> list<Contract> {
      route: "GET /v1/contracts"
      roles: ops, admin
      status: 200
      effects: store.find, auth.actor
      errors: Unauthorized, Forbidden
      post: result != null
      on error Unauthorized: result != null
      on error Forbidden: result != null
    }

    // Accepts NDJSON PDU segments: one object per line with watts and minutes.
    // The text is stored in S3 and reading_batch wakes the Go Metering worker.
    auth op submitBatch(contractId: string, pduId: string,
                        readings: string) -> BatchAck {
      route: "POST /v1/contracts/:contractId/batches"
      roles: customer
      status: 201
      effects: store.fetch, store.insert, files.put, events.publish,
              auth.actor, uuid.new
      errors: Unauthorized, Forbidden, NotFound, Invalid, Conflict
      post: result.readings > 0
      on error Unauthorized: contractId != null
      on error Forbidden: contractId != null
      on error NotFound: contractId != null
      on error Invalid: contractId != null
      on error Conflict: contractId != null
    }

    auth op batch(batchId: string) -> Batch {
      route: "GET /v1/batches/:batchId"
      roles: customer, ops, admin
      status: 200
      effects: store.fetch, auth.actor
      errors: Unauthorized, Forbidden, NotFound
      post: result.id != null
      on error Unauthorized: batchId != null
      on error Forbidden: batchId != null
      on error NotFound: batchId != null
    }

    auth op batchCsv(batchId: string) -> bytes {
      route: "GET /v1/batches/:batchId/assessment.csv"
      roles: customer, ops, admin
      file: "text/csv", "assessment.csv"
      effects: store.fetch, files.getBytes, auth.actor
      errors: Unauthorized, Forbidden, NotFound
      post: result != null
      on error Unauthorized: batchId != null
      on error Forbidden: batchId != null
      on error NotFound: batchId != null
    }

    // Ops closes a period for a contract: aggregates assessments, creates the
    // Invoice, writes its CSV to S3 and mails the customer.
    auth op issueInvoice(contractId: string, period: string) -> Invoice {
      route: "POST /v1/contracts/:contractId/invoice"
      roles: ops, admin
      status: 201
      effects: store.fetch, store.find, store.count, store.aggregate,
              store.insert, store.update, files.put, mail.send, auth.actor,
              uuid.new
      errors: Unauthorized, Forbidden, NotFound, Invalid, Conflict
      post: result.id != null
      on error Unauthorized: contractId != null
      on error Forbidden: contractId != null
      on error NotFound: contractId != null
      on error Invalid: contractId != null
      on error Conflict: contractId != null
    }

    auth op invoice(invoiceId: string) -> Invoice {
      route: "GET /v1/invoices/:invoiceId"
      roles: customer, ops, admin
      status: 200
      effects: store.fetch, auth.actor
      errors: Unauthorized, Forbidden, NotFound
      post: result.id != null
      on error Unauthorized: invoiceId != null
      on error Forbidden: invoiceId != null
      on error NotFound: invoiceId != null
    }

    auth op invoiceFile(invoiceId: string) -> bytes {
      route: "GET /v1/invoices/:invoiceId/file"
      roles: customer, ops, admin
      file: "text/csv", "invoice.csv"
      effects: store.fetch, files.getBytes, auth.actor
      errors: Unauthorized, Forbidden, NotFound
      post: result != null
      on error Unauthorized: invoiceId != null
      on error Forbidden: invoiceId != null
      on error NotFound: invoiceId != null
    }

    auth op board() -> Board {
      route: "GET /v1/board"
      roles: admin
      status: 200
      effects: store.count, store.aggregate, analytics.select, auth.actor
      errors: Unauthorized, Forbidden
      post: result.contracts >= 0
      on error Unauthorized: result != null
      on error Forbidden: result != null
    }

    // Settlement assessed a batch; Node fences the row and records the assessment.
    job postAssessment(batchId: string, contractId: string, customerId: string,
                       hallId: string, region: string, pduId: string,
                       readings: int, peakWatts: int, energyWh: int,
                       overageWh: int, overLimitMinutes: int,
                       contractedKw: int, code: string, severity: string,
                       chargeCents: int, tariffCentsPerKwh: int, reason: string,
                       summaryKey: string, csvKey: string) {
      on: events.assessment_ready
      retry: 3
      effects: store.find, store.fetch, store.insert, store.update,
              store.updateWhere, mail.send
      errors: none
    }
  }
}

// Reads the contract snapshot and the NDJSON PDU batch from S3, computes peak
// watts, energy Wh, over-limit minutes and overage Wh, writes
// checked/<batchId>.json and publishes meter_checked for the Python settler.
service Metering : http {
  language: go
  uses events: queue
  uses files: blob

  effects {
    allow events.publish, files.get, files.put
  }

  contract {
    public op ping() -> { ok: bool } {
      route: "GET /v1/ping"
      status: 200
      errors: none
      post: result.ok
    }

    job meterBatch(batchId: string, contractId: string, pduId: string,
                   batchKey: string) {
      on: events.reading_batch
      retry: 3
      effects: events.publish, files.get, files.put
      errors: none
    }
  }
}

// Turns the checked summary into severity and charge: asks UtilityMeter for the
// tariff via io.remote, writes assessment JSON and CSV to S3, appends a
// PowerMetric row to ClickHouse and publishes assessment_ready for Node.
service Settlement : http {
  language: python
  uses events: queue
  uses files: blob
  uses analytics: olap(orderBy: "recordedAt")

  effects {
    allow events.publish, files.get, files.put, analytics.append,
          UtilityMeter.tariff
  }

  contract {
    public op ping() -> { ok: bool } {
      route: "GET /v1/ping"
      status: 200
      errors: none
      post: result.ok
    }

    job settleBatch(batchId: string, contractId: string, customerId: string,
                    customerEmail: string, hallId: string, region: string,
                    pduId: string, readings: int, peakWatts: int,
                    energyWh: int, overageWh: int, overLimitMinutes: int,
                    contractedKw: int, code: string, summaryKey: string,
                    reason: string) {
      on: events.meter_checked
      retry: 3
      effects: events.publish, files.get, files.put, analytics.append,
               UtilityMeter.tariff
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
  bind UtilityMeter -> endpoint(url: "http://localhost:9097")
  deploy docker
}

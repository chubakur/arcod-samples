module pharmacy_network @0.1.0 {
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

// Pharmacy network: pharmacists keep stock lots (with DataMatrix marking
// codes) at branches, enter prescriptions and accept returns. Node Api is the
// door and the only SQL writer: it snapshots prescriptions, stock and returns
// to S3 and publishes events. Go Labeler reads the stock snapshot, validates
// the GTIN check digit in the marking code and the expiry date, claims the
// prescription in Redis KV and writes checked/<id>.json. Python Dispenser calls
// the external Manufacturer service to verify the batch, computes insurance
// coverage and the patient copay, writes labels/prepared JSON and appends
// DispenseMetric to ClickHouse. A Node job fences the prescription, decrements
// the StockLot, records the Dispense row and mails the patient. Python Returner
// asks the Manufacturer for an RMA, writes the return act CSV and ReturnMetric;
// a Node job restocks the lot or rejects the return and mails the patient.
//
//   Api (Node)        HTTP door, SQL state, S3 snapshots/CSV, mail.
//   Labeler (Go)      consumer on prescription_entered: marking code GTIN,
//                     expiry, stock availability, KV claim.
//   Dispenser (Py)    consumer on prescription_checked: Manufacturer
//                     verifyBatch, coverage/copay, label CSV, OLAP metric.
//   Returner (Py)     consumer on return_requested: Manufacturer requestRma,
//                     return act CSV, OLAP metric.
//   Api jobs          finalizePrescription and finalizeReturn: fence, stock,
//                     Dispense row, branch counters, decision mail.
//
// External systems: PostgreSQL, Redis (cache + queue), MinIO/S3, Keycloak,
// Mailpit, ClickHouse and the Manufacturer HTTP mock. Seven. Three languages,
// five consumers.

error Unauthorized status 401
error Forbidden status 403
error NotFound status 404
error Invalid status 400
error Conflict status 409

type Branch = {
  id: string,
  code: string,
  name: string,
  city: string,
  dispensed: int,
  returned: int,
  copayCents: int,
  coveredCents: int,
  createdAt: datetime,
  updatedAt: datetime
}

type Drug = {
  id: string,
  sku: string,
  gtin: string,
  name: string,
  priceCents: int,
  insuranceCovered: bool,
  createdAt: datetime
}

type StockLot = {
  id: string,
  branchId: string,
  branchCode: string,
  drugSku: string,
  batchNo: string,
  markingCode: string,
  gtin: string,
  expiresOn: string,
  qty: int,
  state: string,
  createdAt: datetime,
  updatedAt: datetime
}

type Prescription = {
  id: string,
  number: string,
  branchId: string,
  branchCode: string,
  patientEmail: email,
  drugSku: string,
  drugName: string,
  quantity: int,
  doctor: string,
  insuranceCovered: bool,
  state: string,
  reason: string,
  lotId: string,
  batchNo: string,
  markingCode: string,
  gtin: string,
  verifyNo: string,
  unitPriceCents: int,
  totalCents: int,
  rebateCents: int,
  coveredCents: int,
  copayCents: int,
  preparedKey: string,
  labelKey: string,
  actKey: string,
  dispensedAt: string,
  returnedAt: string,
  createdAt: datetime,
  updatedAt: datetime
}

type PrescriptionAck = {
  prescriptionId: string,
  prescriptionKey: string,
  number: string,
  patientEmail: email,
  branchCode: string,
  drugSku: string,
  quantity: int
}

type Dispense = {
  id: string,
  prescriptionId: string,
  number: string,
  patientEmail: email,
  branchId: string,
  branchCode: string,
  drugSku: string,
  drugName: string,
  quantity: int,
  lotId: string,
  batchNo: string,
  markingCode: string,
  gtin: string,
  verifyNo: string,
  unitPriceCents: int,
  totalCents: int,
  rebateCents: int,
  coveredCents: int,
  copayCents: int,
  labelKey: string,
  createdAt: datetime
}

type ReturnRequest = {
  id: string,
  prescriptionId: string,
  number: string,
  patientEmail: email,
  branchId: string,
  branchCode: string,
  drugSku: string,
  drugName: string,
  quantity: int,
  unitPriceCents: int,
  lotId: string,
  batchNo: string,
  markingCode: string,
  reason: string,
  state: string,
  rmaNo: string,
  creditCents: int,
  actKey: string,
  createdAt: datetime,
  updatedAt: datetime
}

type ReturnAck = {
  returnId: string,
  returnKey: string,
  prescriptionId: string,
  state: string
}

type DispenseMetric = {
  id: string,
  prescriptionId: string,
  branchCode: string,
  drugSku: string,
  quantity: int,
  totalCents: int,
  rebateCents: int,
  coveredCents: int,
  copayCents: int,
  state: string,
  recordedAt: datetime
}

type ReturnMetric = {
  id: string,
  returnId: string,
  prescriptionId: string,
  branchCode: string,
  drugSku: string,
  quantity: int,
  reason: string,
  state: string,
  creditCents: int,
  recordedAt: datetime
}

type Board = {
  branches: int,
  drugs: int,
  prescriptions: int,
  dispensed: int,
  returned: int,
  rejected: int,
  dispenseRows: int,
  returnRequests: int,
  returnsApproved: int,
  copayCents: int,
  coveredCents: int,
  rebateCents: int,
  returnCreditCents: int,
  dispenseMetrics: int,
  returnMetrics: int
}

type VerifyRequest = {
  sku: string,
  batchNo: string,
  markingCode: string,
  quantity: int
}

type VerifyReply = {
  authentic: bool,
  rebateCents: int,
  verifyNo: string
}

type RmaRequest = {
  sku: string,
  batchNo: string,
  markingCode: string,
  quantity: int,
  reason: string
}

type RmaReply = {
  approved: bool,
  creditCents: int,
  rmaNo: string
}

external service Manufacturer : http {
  contract {
    op verifyBatch(request: VerifyRequest) -> VerifyReply {
      route: "POST /v1/verify-batch"
    }

    op requestRma(request: RmaRequest) -> RmaReply {
      route: "POST /v1/rma"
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

  roles: pharmacist, admin

  effects {
    allow store.insert, store.fetch, store.find, store.update, store.updateWhere,
          store.count, store.aggregate,
          cache.claim,
          events.publish,
          files.put, files.get, files.getBytes,
          analytics.select,
          mail.send,
          auth.actor,
          uuid.new
    deny net, fs, exec
  }

  rules {
    unique Branch.code
    unique Drug.sku
    unique StockLot.markingCode
    unique Prescription.number
    unique Dispense.prescriptionId
    unique ReturnRequest.prescriptionId
    index StockLot.branchId
    index StockLot.drugSku
    index Prescription.branchId
    index Prescription.state
    index ReturnRequest.prescriptionId
  }

  contract {
    public op ping() -> { ok: bool } {
      route: "GET /v1/ping"
      status: 200
      errors: none
      post: result.ok
    }

    auth op registerBranch(name: string, code: string, city: string) -> Branch {
      route: "POST /v1/branches"
      roles: admin
      status: 201
      effects: store.find, store.insert, auth.actor, uuid.new
      errors: Unauthorized, Forbidden, Invalid, Conflict
      post: result.id != null
      on error Unauthorized: code != null
      on error Forbidden: code != null
      on error Invalid: code != null
      on error Conflict: code != null
    }

    auth op branches() -> list<Branch> {
      route: "GET /v1/branches"
      roles: pharmacist, admin
      status: 200
      effects: store.find, auth.actor
      errors: Unauthorized, Forbidden
      post: result != null
      on error Unauthorized: result != null
      on error Forbidden: result != null
    }

    auth op branch(branchId: string) -> Branch {
      route: "GET /v1/branches/:branchId"
      roles: pharmacist, admin
      status: 200
      effects: store.fetch, auth.actor
      errors: Unauthorized, Forbidden, NotFound
      post: result.id != null
      on error Unauthorized: branchId != null
      on error Forbidden: branchId != null
      on error NotFound: branchId != null
    }

    auth op registerDrug(sku: string, gtin: string, name: string,
                         priceCents: int, insuranceCovered: bool) -> Drug {
      route: "POST /v1/drugs"
      roles: admin
      status: 201
      effects: store.find, store.insert, auth.actor, uuid.new
      errors: Unauthorized, Forbidden, Invalid, Conflict
      post: result.id != null
      on error Unauthorized: sku != null
      on error Forbidden: sku != null
      on error Invalid: sku != null
      on error Conflict: sku != null
    }

    auth op drugs() -> list<Drug> {
      route: "GET /v1/drugs"
      roles: pharmacist, admin
      status: 200
      effects: store.find, auth.actor
      errors: Unauthorized, Forbidden
      post: result != null
      on error Unauthorized: result != null
      on error Forbidden: result != null
    }

    auth op addStock(branchId: string, drugSku: string, batchNo: string,
                     markingCode: string, expiresOn: string, qty: int) -> StockLot {
      route: "POST /v1/branches/:branchId/stock"
      roles: pharmacist
      status: 201
      effects: store.fetch, store.find, store.insert, files.put, auth.actor, uuid.new
      errors: Unauthorized, Forbidden, NotFound, Invalid, Conflict
      post: result.id != null
      on error Unauthorized: batchNo != null
      on error Forbidden: batchNo != null
      on error NotFound: batchNo != null
      on error Invalid: batchNo != null
      on error Conflict: batchNo != null
    }

    auth op createPrescription(branchId: string, number: string,
                               patientEmail: string, drugSku: string,
                               quantity: int, doctor: string) -> PrescriptionAck {
      route: "POST /v1/prescriptions"
      roles: pharmacist
      status: 201
      effects: store.fetch, store.insert, files.put, events.publish, auth.actor, uuid.new
      errors: Unauthorized, Forbidden, NotFound, Invalid, Conflict
      post: result.prescriptionId != null
      on error Unauthorized: number != null
      on error Forbidden: number != null
      on error NotFound: number != null
      on error Invalid: number != null
      on error Conflict: number != null
    }

    auth op prescription(prescriptionId: string) -> Prescription {
      route: "GET /v1/prescriptions/:prescriptionId"
      roles: pharmacist, admin
      status: 200
      effects: store.fetch, auth.actor
      errors: Unauthorized, Forbidden, NotFound
      post: result.id != null
      on error Unauthorized: prescriptionId != null
      on error Forbidden: prescriptionId != null
      on error NotFound: prescriptionId != null
    }

    auth op prescriptionLabel(prescriptionId: string) -> bytes {
      route: "GET /v1/prescriptions/:prescriptionId/label.csv"
      roles: pharmacist, admin
      file: "text/csv", "label.csv"
      effects: store.fetch, files.getBytes, auth.actor
      errors: Unauthorized, Forbidden, NotFound
      post: result != null
      on error Unauthorized: prescriptionId != null
      on error Forbidden: prescriptionId != null
      on error NotFound: prescriptionId != null
    }

    auth op requestReturn(prescriptionId: string, reason: string) -> ReturnAck {
      route: "POST /v1/prescriptions/:prescriptionId/returns"
      roles: pharmacist
      status: 201
      effects: store.fetch, store.find, store.insert, files.put,
              events.publish, auth.actor, uuid.new
      errors: Unauthorized, Forbidden, NotFound, Invalid, Conflict
      post: result.returnId != null
      on error Unauthorized: reason != null
      on error Forbidden: reason != null
      on error NotFound: reason != null
      on error Invalid: reason != null
      on error Conflict: reason != null
    }

    auth op returnRequest(returnId: string) -> ReturnRequest {
      route: "GET /v1/returns/:returnId"
      roles: pharmacist, admin
      status: 200
      effects: store.fetch, auth.actor
      errors: Unauthorized, Forbidden, NotFound
      post: result.id != null
      on error Unauthorized: returnId != null
      on error Forbidden: returnId != null
      on error NotFound: returnId != null
    }

    auth op returnAct(returnId: string) -> bytes {
      route: "GET /v1/returns/:returnId/act.csv"
      roles: pharmacist, admin
      file: "text/csv", "return.csv"
      effects: store.fetch, files.getBytes, auth.actor
      errors: Unauthorized, Forbidden, NotFound
      post: result != null
      on error Unauthorized: returnId != null
      on error Forbidden: returnId != null
      on error NotFound: returnId != null
    }

    auth op board() -> Board {
      route: "GET /v1/board"
      roles: admin
      status: 200
      effects: store.count, store.aggregate, analytics.select, auth.actor
      errors: Unauthorized, Forbidden
      post: result.prescriptions >= 0
      on error Unauthorized: result != null
      on error Forbidden: result != null
    }

    // Dispenser approved or rejected the prescription; Node fences it,
    // decrements the lot, records Dispense and mails the patient.
    job finalizePrescription(prescriptionId: string, preparedKey: string,
                             state: string, reason: string) {
      on: events.prescription_prepared
      retry: 3
      effects: store.fetch, store.find, store.insert, store.update,
              store.updateWhere, files.get, files.put, mail.send
      errors: none
    }

    // Returner decided the RMA; Node restocks the lot on approval and mails
    // the patient either way.
    job finalizeReturn(returnId: string, prescriptionId: string, state: string,
                       rmaNo: string, creditCents: int, reason: string,
                       actKey: string) {
      on: events.return_decided
      retry: 3
      effects: store.fetch, store.update, store.updateWhere, files.put, mail.send
      errors: none
    }
  }
}

// Reads the prescription and stock snapshots from S3, validates the DataMatrix
// marking code GTIN check digit and the lot expiry, claims the prescription in
// Redis KV and writes checked/<prescriptionId>.json for Dispenser.
service Labeler : http {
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

    job labelPrescription(prescriptionId: string, prescriptionKey: string,
                          branchId: string, drugSku: string) {
      on: events.prescription_entered
      retry: 3
      effects: cache.claim, cache.release, files.get, files.put, events.publish
      errors: none
    }
  }
}

// Verifies the chosen batch with the Manufacturer service, computes insurance
// coverage and patient copay, writes the label CSV, prepared JSON and
// DispenseMetric in ClickHouse, then publishes prescription_prepared.
service Dispenser : http {
  language: python
  uses events: queue
  uses files: blob
  uses analytics: olap(orderBy: "recordedAt")

  effects {
    allow events.publish, files.get, files.put, analytics.append,
          Manufacturer.verifyBatch
  }

  contract {
    public op ping() -> { ok: bool } {
      route: "GET /v1/ping"
      status: 200
      errors: none
      post: result.ok
    }

    job dispensePrescription(prescriptionId: string, checkedKey: string) {
      on: events.prescription_checked
      retry: 3
      effects: events.publish, files.get, files.put, analytics.append,
               Manufacturer.verifyBatch
      errors: none
    }
  }
}

// Asks the Manufacturer for an RMA, writes the return act CSV and
// ReturnMetric in ClickHouse, then publishes return_decided.
service Returner : http {
  language: python
  uses events: queue
  uses files: blob
  uses analytics: olap(orderBy: "recordedAt")

  effects {
    allow events.publish, files.get, files.put, analytics.append,
          Manufacturer.requestRma
  }

  contract {
    public op ping() -> { ok: bool } {
      route: "GET /v1/ping"
      status: 200
      errors: none
      post: result.ok
    }

    job returnPrescription(returnId: string, prescriptionId: string,
                           returnKey: string) {
      on: events.return_requested
      retry: 3
      effects: events.publish, files.get, files.put, analytics.append,
               Manufacturer.requestRma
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
  bind Manufacturer -> endpoint(url: "http://localhost:9096")
  deploy docker
}

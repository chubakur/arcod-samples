module payroll_run @0.1.0 {
  meta {
    owner: "@genry"
    status: "draft"
    since: "2026-12-01"
  }
}

use capability arcod.std.sql @1
use capability arcod.std.queue @1
use capability arcod.std.blob @1
use capability arcod.std.mail @1
use capability arcod.std.identity @1
use capability arcod.std.ids @1

// A payroll run system. HR keeps employees, employees submit a monthly
// timesheet, and a run turns timesheets into payslips: the Python payroll desk
// owns the country tax and social contribution tables and computes every
// payslip. Approval sends the net lines to the Go banker, which validates every
// IBAN and builds the bank CSV, and to the bank gateway; the CSV lands in S3,
// remittance letters go out through Mailpit, and two consumers (Go
// reconciliation, Python audit) read the paid event.
//
//   Node edge   -> Postgres, Redis, S3, Keycloak, Mailpit, Python, Go, bank
//   Python desk -> tax/social tables, payslip HTTP op, audit consumer
//   Go banker   -> IBAN validation + bank CSV HTTP op, reconcile consumer

type Employee = {
  id: string,
  username: string,
  name: string,
  email: email,
  country: string,
  iban: string,
  baseSalaryCents: int,
  active: bool,
  createdAt: datetime
}

type Timesheet = {
  id: string,
  employeeId: string,
  month: string,
  daysWorked: int,
  overtimeHours: int,
  submittedAt: datetime
}

// phase: draft | paid | blocked | failed.
type PayRun = {
  id: string,
  month: string,
  createdBy: string,
  phase: string,
  employeeCount: int,
  grossCents: int,
  taxCents: int,
  socialCents: int,
  netCents: int,
  bankRef: string?,
  bankKey: string?,
  failReason: string?,
  createdAt: datetime,
  approvedAt: datetime?
}

type Payslip = {
  id: string,
  runId: string,
  employeeId: string,
  employeeName: string,
  employeeEmail: email,
  username: string,
  iban: string,
  grossCents: int,
  taxCents: int,
  socialCents: int,
  netCents: int
}

type PayrollResult = {
  taxCents: int,
  socialCents: int,
  netCents: int,
  taxBps: int,
  socialBps: int
}

type BankFile = {
  valid: bool,
  reason: string,
  count: int,
  netCents: int,
  csv: string
}

type BankAck = {
  ref: string,
  accepted: bool,
  message: string
}

type AuditTotals = {
  runs: int,
  netCents: int
}

type ReconState = {
  state: string,
  lines: int,
  mismatched: int
}

type PayRunStats = {
  employees: int,
  runs: int,
  paid: int,
  blocked: int,
  payslips: int,
  grossCents: int,
  netCents: int,
  auditRuns: int,
  auditNetCents: int
}

error Unauthorized
error Invalid
error NotFound
error Forbidden
error Conflict
error Unavailable

// The employer's bank gateway. It is idempotent by run id and returns one
// payment reference for the whole batch.
external service BankApi : http {
  contract {
    op submit(runId: string, count: int, netCents: int, currency: string) -> BankAck {
      route: "POST /bank/payments"
    }
  }
}

// The Python payroll desk: country rules live there, not in Node.
external service PayrollApi : http {
  contract {
    op payslip(grossCents: int, country: string) -> PayrollResult {
      route: "POST /v1/payroll/payslip"
    }
    op audit() -> AuditTotals {
      route: "GET /v1/payroll/audit"
    }
  }
}

// The Go banker builds and validates the payment file.
external service BankerApi : http {
  contract {
    op bankFile(linesJson: string, expectedNetCents: int) -> BankFile {
      route: "POST /v1/banker/bank-file"
    }
  }
}

service Api : http {
  uses store: sql
  uses events: queue
  uses files: blob
  uses mail: mail
  uses auth: identity
  uses uuid: ids
  uses marks: kv

  roles: admin

  effects {
    allow store.insert, store.fetch, store.find, store.update,
          store.count, store.aggregate,
          events.publish, events.dead,
          files.putBytes, files.getBytes,
          mail.send, auth.actor, uuid.new, marks.get,
          PayrollApi.payslip, PayrollApi.audit,
          BankerApi.bankFile, BankApi.submit
    deny net, fs, exec
  }

  rules {
    unique Employee.username
    unique Timesheet.(employeeId, month)
    unique PayRun.month
  }

  contract {
    auth op createEmployee(name: string, username: string, email: email, country: string, iban: string, baseSalaryCents: int) -> Employee {
      route: "POST /v1/employees"
      roles: admin
      effects: store.insert, store.find, auth.actor, uuid.new
      errors: Unauthorized, Forbidden, Invalid, Conflict
      post: result.id != null
      on error Unauthorized: username != null
      on error Forbidden: username != null
      on error Invalid: username != null
      on error Conflict: username != null
    }

    auth op listEmployees() -> list<Employee> {
      route: "GET /v1/employees"
      roles: admin
      effects: store.find, auth.actor
      errors: Unauthorized, Forbidden
      post: result != null
      on error Unauthorized: result != null
      on error Forbidden: result != null
    }

    auth op submitTimesheet(month: string, daysWorked: int, overtimeHours: int) -> Timesheet {
      route: "POST /v1/timesheets"
      effects: store.find, store.insert, auth.actor, uuid.new
      errors: Unauthorized, Invalid, NotFound, Conflict
      post: result.id != null
      on error Unauthorized: month != null
      on error Invalid: month != null
      on error NotFound: month != null
      on error Conflict: month != null
    }

    auth op myPayslips() -> list<Payslip> {
      route: "GET /v1/my/payslips"
      effects: store.find, auth.actor
      errors: Unauthorized
      post: result != null
      on error Unauthorized: result != null
    }

    auth op createRun(month: string) -> PayRun {
      route: "POST /v1/runs"
      roles: admin
      effects: store.find, store.insert, auth.actor, uuid.new, PayrollApi.payslip
      errors: Unauthorized, Forbidden, Invalid, Conflict, Unavailable
      post: result.id != null
      on error Unauthorized: month != null
      on error Forbidden: month != null
      on error Invalid: month != null
      on error Conflict: month != null
      on error Unavailable: month != null
    }

    auth op approveRun(runId: string) -> PayRun {
      route: "POST /v1/runs/:runId/approve"
      status: 200
      roles: admin
      effects: store.fetch, store.find, store.update, events.publish,
              files.putBytes, mail.send, auth.actor,
              BankerApi.bankFile, BankApi.submit
      errors: Unauthorized, Forbidden, NotFound, Conflict, Unavailable
      post: result.phase == "paid"
      on error Unauthorized: runId != null
      on error Forbidden: runId != null
      on error NotFound: runId != null
      on error Conflict: runId != null
      on error Unavailable: runId != null
    }

    auth op payRun(runId: string) -> PayRun {
      route: "GET /v1/runs/:runId"
      roles: admin
      effects: store.fetch, auth.actor
      errors: Unauthorized, Forbidden, NotFound
      post: result.id != null
      on error Unauthorized: runId != null
      on error Forbidden: runId != null
      on error NotFound: runId != null
    }

    auth op bankFile(runId: string) -> bytes {
      route: "GET /v1/runs/:runId/bank-file"
      file: "text/csv", "bank.csv"
      roles: admin
      effects: store.fetch, files.getBytes, auth.actor
      errors: Unauthorized, Forbidden, NotFound, Conflict
      post: result != null
      on error Unauthorized: runId != null
      on error Forbidden: runId != null
      on error NotFound: runId != null
      on error Conflict: runId != null
    }

    auth op reconciliation(runId: string) -> ReconState {
      route: "GET /v1/runs/:runId/reconciliation"
      roles: admin
      effects: store.fetch, marks.get, auth.actor
      errors: Unauthorized, Forbidden, NotFound
      post: result.state != null
      on error Unauthorized: runId != null
      on error Forbidden: runId != null
      on error NotFound: runId != null
    }

    auth op stats() -> PayRunStats {
      route: "GET /v1/stats"
      roles: admin
      effects: store.count, store.aggregate, auth.actor, PayrollApi.audit
      errors: Unauthorized, Forbidden
      post: result.employees >= 0
      on error Unauthorized: result != null
      on error Forbidden: result != null
    }

    public op dead() -> list<string> {
      route: "GET /v1/dead"
      effects: events.dead
      errors: none
      post: result != null
    }
  }
}

// Go banker: validates IBANs and builds the CSV. The reconcile consumer is the
// asynchronous half: it re-checks the same lines and records a verdict in Redis.
service Banker : http {
  language: go
  uses events: queue
  uses ledger: kv

  effects {
    allow ledger.set
  }

  contract {
    public op ping() -> { ok: bool } {
      route: "GET /v1/banker/ping"
      errors: none
      post: result.ok
    }

    public op bankFile(linesJson: string, expectedNetCents: int) -> BankFile {
      route: "POST /v1/banker/bank-file"
      status: 200
      errors: none
      post: result.reason != null
    }

    job reconcile(runId: string, linesJson: string) {
      on: events.exports
      retry: 3
      effects: ledger.set
      errors: none
    }
  }
}

// Python payroll desk: country tax/social tables, the payslip op and the paid
// audit counters.
service Payroll : http {
  language: python
  uses events: queue
  uses calcs: kv

  effects {
    allow calcs.get, calcs.set
  }

  contract {
    public op payslip(grossCents: int, country: string) -> PayrollResult {
      route: "POST /v1/payroll/payslip"
      errors: Invalid
      post: result.netCents >= 0
      on error Invalid: grossCents >= 0
    }

    public op audit() -> AuditTotals {
      route: "GET /v1/payroll/audit"
      errors: none
      post: result.runs >= 0
    }

    job auditPaid(runId: string, netCents: int) {
      on: events.audit
      retry: 3
      effects: calcs.get, calcs.set
      errors: none
    }
  }
}

environment dev {
  bind store -> postgres(host: "db", port: 5432)
  bind events -> redis(host: "queue", port: 6379)
  bind files -> s3(host: "s3", port: 9000)
  bind mail -> mailpit
  bind auth -> keycloak(host: "idp", import: "realm.json")
  bind uuid -> local
  bind marks -> redis(host: "queue", port: 6379)
  bind ledger -> redis(host: "queue", port: 6379)
  bind calcs -> redis(host: "queue", port: 6379)
  bind BankApi -> endpoint(url: "http://localhost:8093")
  bind PayrollApi -> endpoint(url: "http://service-payroll:3000")
  bind BankerApi -> endpoint(url: "http://service-banker:3000")
  deploy docker
}

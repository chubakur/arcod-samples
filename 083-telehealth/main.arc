module telehealth @0.1.0 {
  meta {
    owner: "@genry"
    status: draft
    since: "2026-12-08"
  }
}

use capability arcod.std.sql @1
use capability arcod.std.kv @1
use capability arcod.std.queue @1
use capability arcod.std.blob @1
use capability arcod.std.mail @1
use capability arcod.std.identity @1
use capability arcod.std.stream @1
use capability arcod.std.ids @1

// Telehealth visit control. A patient books a slot; eligibility is checked
// against the insurer, the visit is a live video room with a websocket feed,
// prescriptions are reviewed for allergies, and the claim is assembled and
// adjudicated asynchronously.
//
//   Api (Node)      the public door: patients, bookings, the live session and
//                   its websocket topic, prescriptions, claims and mail.
//   Pharmacist (Go) a consumer on prescription_requested: reads the patient
//                   and the prescription row, checks the allergy list and
//                   publishes the verdict.
//   Claims (Python) a consumer on claim_requested: reads the visit notes from
//                   S3 and builds the CSV claim document.
//
// External systems: PostgreSQL, Redis (queue + kv + stream), MinIO/S3,
// Keycloak, Mailpit and the vendor mock (insurer + video rooms). Three
// runtimes, five consumers, and no single runtime owns the flow.

type Patient = {
  id: string,
  ownerId: string,
  email: email,
  name: string,
  memberId: string,
  plan: string,
  allergies: string,
  createdAt: datetime
}

type Appointment = {
  id: string,
  patientId: string,
  patientEmail: email,
  clinicianEmail: email,
  slotAt: datetime,
  slotKey: string,
  reason: string,
  status: string,
  coverage: string,
  copayCents: int,
  roomUrl: string,
  notesKey: string,
  claimId: string,
  reminderSent: int,
  createdAt: datetime,
  updatedAt: datetime
}

type Prescription = {
  id: string,
  appointmentId: string,
  patientId: string,
  drug: string,
  dose: string,
  refills: int,
  status: string,
  note: string,
  createdAt: datetime
}

type Claim = {
  id: string,
  appointmentId: string,
  patientId: string,
  amountCents: int,
  approvedCents: int,
  patientCents: int,
  claimRef: string,
  receiptKey: string,
  status: string,
  submittedAt: datetime,
  settledAt: datetime,
  createdAt: datetime
}

type PatientAck = { id: string, email: email, memberId: string, plan: string }
type AppointmentAck = {
  id: string,
  status: string,
  copayCents: int,
  roomUrl: string,
  claimId: string
}
type PrescriptionAck = { id: string, status: string, note: string }
type Stats = {
  patients: int,
  appointments: int,
  covered: int,
  settled: int,
  claims: int,
  approvedCents: int
}

// Somebody else's systems: the insurer decides eligibility and adjudicates a
// claim; the video vendor mints a room. One mock answers both.
external service Insurer : http {
  contract {
    op eligibility(memberId: string, plan: string, reason: string) -> {
      eligible: int, copayCents: int, note: string
    } {
      route: "POST /eligibility"
    }
    op claims(claimId: string, memberId: string, diagnosis: string, amountCents: int) -> {
      claimRef: string, approvedCents: int, patientCents: int, note: string
    } {
      route: "POST /claims"
    }
  }
}

external service VideoVendor : http {
  contract {
    op room(appointmentId: string, clinicianEmail: string) -> {
      roomUrl: string, roomId: string
    } {
      route: "POST /rooms"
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
  uses cache: kv(ttl: 900s)
  uses events: queue
  uses files: blob
  uses mail: mail
  uses auth: identity
  uses live: stream
  uses uuid: ids

  effects {
    allow store.insert, store.fetch, store.find, store.update, store.count,
          cache.claim,
          events.publish, events.publishLater,
          files.put,
          mail.send, auth.actor, uuid.new, live.publish,
          Insurer.eligibility, VideoVendor.room
    deny net, fs, exec
  }

  rules {
    unique Patient.memberId
    unique Appointment.slotKey
    unique Claim.appointmentId
    index Prescription.appointmentId
  }

  contract {
    public op ping() -> { ok: bool } {
      route: "GET /v1/ping"
      status: 200
      errors: none
      post: result.ok
    }

    // A websocket handshake asks this body before 101: a session topic belongs
    // to the patient who booked it. The token may arrive as ?token= (fixed in
    // #114) or as the Authorization header; both must see the same actor.
    auth stream op canJoin(topic: string) -> bool {
      effects: store.fetch, auth.actor
      errors: Unauthorized
      post: result != null
    }

    auth op registerPatient(name: string, memberId: string, plan: string, allergies: string) -> PatientAck {
      route: "POST /v1/patients"
      status: 201
      effects: store.insert, store.find, auth.actor, uuid.new
      errors: Unauthorized, Conflict, Invalid
      post: result.id != null
      on error Unauthorized: name != null
      on error Conflict: memberId != null
      on error Invalid: name != null
    }

    // Booking writes the appointment and two messages: one for the coverage
    // pass and one delayed reminder. The confirmation letter is the only
    // synchronous side effect.
    auth op bookAppointment(patientId: string, slotAt: string, clinicianEmail: string, reason: string) -> AppointmentAck {
      route: "POST /v1/appointments"
      status: 201
      effects: store.fetch, store.find, store.insert, store.update,
               events.publishLater,
               mail.send, auth.actor, uuid.new, Insurer.eligibility
      errors: Unauthorized, NotFound, Conflict, Invalid
      post: result.id != null
      on error Unauthorized: patientId != null
      on error NotFound: patientId != null
      on error Conflict: patientId != null
      on error Invalid: patientId != null
    }

    auth op appointment(appointmentId: string) -> Appointment {
      route: "GET /v1/appointments/:appointmentId"
      status: 200
      effects: store.fetch, auth.actor
      errors: Unauthorized, NotFound, Forbidden
      post: result.id != null
      on error Unauthorized: appointmentId != null
      on error NotFound: appointmentId != null
      on error Forbidden: appointmentId != null
    }

    // Start is a vendor call plus a live event on the session topic.
    auth op startSession(appointmentId: string) -> AppointmentAck {
      route: "POST /v1/appointments/:appointmentId/session"
      status: 200
      effects: store.fetch, store.update, live.publish, auth.actor,
               VideoVendor.room
      errors: Unauthorized, NotFound, Forbidden, Invalid, Unavailable
      post: result.id != null
      on error Unauthorized: appointmentId != null
      on error NotFound: appointmentId != null
      on error Forbidden: appointmentId != null
      on error Invalid: appointmentId != null
      on error Unavailable: appointmentId != null
    }

    // Ending the visit opens a claim and hands the notes object to Python.
    auth op endSession(appointmentId: string, notes: string) -> AppointmentAck {
      route: "POST /v1/appointments/:appointmentId/end"
      status: 202
      effects: store.fetch, store.find, store.insert, store.update,
               files.put, events.publish, live.publish, auth.actor, uuid.new
      errors: Unauthorized, NotFound, Forbidden, Invalid
      post: result.id != null
      on error Unauthorized: appointmentId != null
      on error NotFound: appointmentId != null
      on error Forbidden: appointmentId != null
      on error Invalid: appointmentId != null
    }

    auth op prescribe(appointmentId: string, drug: string, dose: string, refills: int) -> PrescriptionAck {
      route: "POST /v1/appointments/:appointmentId/prescriptions"
      status: 201
      effects: store.fetch, store.insert, events.publish, auth.actor, uuid.new
      errors: Unauthorized, NotFound, Forbidden, Invalid
      post: result.id != null
      on error Unauthorized: appointmentId != null
      on error NotFound: appointmentId != null
      on error Forbidden: appointmentId != null
      on error Invalid: appointmentId != null
    }

    auth op prescription(prescriptionId: string) -> Prescription {
      route: "GET /v1/prescriptions/:prescriptionId"
      status: 200
      effects: store.fetch, auth.actor
      errors: Unauthorized, NotFound
      post: result.id != null
      on error Unauthorized: prescriptionId != null
      on error NotFound: prescriptionId != null
    }

    auth op claim(claimId: string) -> Claim {
      route: "GET /v1/claims/:claimId"
      status: 200
      effects: store.fetch, auth.actor
      errors: Unauthorized, NotFound
      post: result.id != null
      on error Unauthorized: claimId != null
      on error NotFound: claimId != null
    }

    auth op stats() -> Stats {
      route: "GET /v1/stats"
      status: 200
      effects: store.count, store.find, auth.actor
      errors: Unauthorized
      post: result.appointments >= 0
      on error Unauthorized: result != null
    }

    // Python called the insurer and built the claim document; the door stores
    // the verdict and mails the patient (cc the clinician). Every service of
    // the module receives the Insurer endpoint URL now (#131).
    job adjudicateClaim(claimId: string, appointmentId: string, patientId: string, amountCents: int, receiptKey: string, approvedCents: int, patientCents: int, claimRef: string) {
      on: events.claim_prepared
      retry: 3
      effects: store.fetch, store.update, mail.send, live.publish
      errors: none
    }

    job prescriptionResult(prescriptionId: string, appointmentId: string, patientId: string, status: string, note: string) {
      on: events.prescription_reviewed
      retry: 2
      effects: store.fetch, mail.send
      errors: none
    }

    // A delayed message, not a timer table: the reminder survives a restart.
    job sendReminder(appointmentId: string) {
      on: events.appointment_reminder
      retry: 2
      effects: store.fetch, store.update, mail.send
      errors: none
    }
  }
}

// Go owns the prescription guard: the patient row carries the allergies, the
// prescription row is read with the record verbs, and the verdict is a row
// plus an event. No Node conventions, no external call.
service Pharmacist : http {
  language: go
  uses store: sql(migrations: false)
  uses events: queue

  effects {
    allow store.fetch, store.update, events.publish
    deny net, fs, exec
  }

  contract {
    public op ping() -> { ok: bool } {
      route: "GET /v1/ping"
      status: 200
      errors: none
      post: result.ok
    }

    job reviewPrescription(prescriptionId: string, appointmentId: string, patientId: string, drug: string, dose: string) {
      on: events.prescription_requested
      retry: 3
      effects: store.fetch, store.update, events.publish
      errors: none
    }
  }
}

// Python builds the claim document from the notes object, submits it to the
// insurer over the endpoint URL the compose emitter now passes to every
// service (#131), and publishes the adjudication. It owns no SQL: the claim
// row is Node's.
service Claims : http {
  language: python
  uses events: queue
  uses files: blob

  effects {
    allow files.get, files.put, events.publish, Insurer.claims
  }

  contract {
    public op ping() -> { ok: bool } {
      route: "GET /v1/ping"
      status: 200
      errors: none
      post: result.ok
    }

    job submitClaim(claimId: string, appointmentId: string, patientId: string, amountCents: int, diagnosis: string, notesKey: string, memberId: string) {
      on: events.claim_requested
      retry: 3
      effects: files.get, files.put, events.publish, Insurer.claims
      errors: none
    }
  }
}

environment dev {
  bind store -> postgres(host: "db", port: 5432)
  bind cache -> redis(host: "queue", port: 6379)
  bind events -> redis(host: "queue", port: 6379)
  bind live -> redis(host: "queue", port: 6379)
  bind files -> s3(host: "s3", port: 9000)
  bind mail -> mailpit
  bind auth -> keycloak(host: "idp", import: "realm.json")
  bind uuid -> local
  bind Insurer -> endpoint(url: "http://host.docker.internal:9099")
  bind VideoVendor -> endpoint(url: "http://host.docker.internal:9099")
  deploy docker
}

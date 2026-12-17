module crew_rotation @0.1.0 {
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
use capability arcod.std.ids @1

// Crew rotation control for an airline. A dispatcher pulls a pairing from the
// crew desk over HTTP, assigns a crew, and publication is a chain: Node opens
// the door and writes the snapshot, Go checks the duty limits against the
// roster and the qualifications in Postgres, Python scores fatigue from the
// pairings in S3 and writes the CSV, Node publishes the roster or blocks it and
// mails every crew member.
//
// External systems: PostgreSQL, Redis (queue + kv), MinIO/S3, Keycloak,
// Mailpit and the crew desk mock. Three runtimes, three consumers.
//
// No runtime owns the whole flow: the door never decides legality, Go never
// mails, Python never publishes a roster.

type CrewMember = {
  id: string,
  code: string,
  name: string,
  role: string,
  base: string,
  email: email,
  status: string,
  flightMinutes: int,
  createdAt: datetime,
  updatedAt: datetime
}

type Qualification = {
  id: string,
  crewId: string,
  kind: string,
  rating: string,
  validUntil: datetime,
  issuer: string,
  createdAt: datetime
}

type Rotation = {
  id: string,
  code: string,
  base: string,
  fleet: string,
  day: string,
  startsAt: datetime,
  endsAt: datetime,
  reportAt: datetime,
  releaseAt: datetime,
  legs: int,
  blockMinutes: int,
  dutyMinutes: int,
  minCrew: int,
  fatigueScore: int,
  violations: int,
  status: string,
  externalRef: string,
  note: string,
  createdAt: datetime,
  updatedAt: datetime
}

type Assignment = {
  id: string,
  rotationId: string,
  crewId: string,
  crewCode: string,
  role: string,
  dutyMinutes: int,
  status: string,
  createdAt: datetime
}

type LegalityCheck = {
  id: string,
  rotationId: string,
  code: string,
  severity: string,
  crewCode: string,
  detail: string,
  createdAt: datetime
}

type CrewAck = { id: string, code: string, name: string, role: string }
type AssignmentAck = { id: string, rotationId: string, crewCode: string, status: string }
type RotationAck = { id: string, code: string, status: string, legs: int }
type Stats = {
  crew: int,
  rotations: int,
  published: int,
  blocked: int,
  violations: int,
  blockMinutes: int
}

// The crew desk is somebody else's system: it owns the pairings and the
// roster ack. The mock answers both routes.
external service CrewDesk : http {
  contract {
    op pairing(base: string, date: string) -> { pairingId: string, legsJson: string } {
      route: "GET /pairings"
    }
    op publishRoster(rotationId: string, code: string, crewJson: string) -> { ack: string } {
      route: "POST /roster"
    }
  }
}

error Unauthorized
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
  uses uuid: ids

  effects {
    allow store.insert, store.fetch, store.find, store.update, store.count,
          cache.claim,
          events.publish,
          files.put, files.get, files.getBytes,
          mail.send, auth.actor, uuid.new,
          CrewDesk.pairing, CrewDesk.publishRoster
    deny net, fs, exec
  }

  rules {
    unique CrewMember.code
    unique Rotation.code
    unique Assignment.(rotationId, crewId)
    index Qualification.crewId
    index Assignment.rotationId
    index LegalityCheck.rotationId
  }

  contract {
    public op ping() -> { ok: bool } {
      route: "GET /v1/ping"
      status: 200
      errors: none
      post: result.ok
    }

    auth op registerCrew(code: string, name: string, role: string, base: string, contact: string) -> CrewAck {
      route: "POST /v1/crew"
      status: 201
      effects: store.insert, auth.actor, uuid.new
      errors: Unauthorized, Invalid, Conflict
      post: result.id != null
      on error Unauthorized: code != null
      on error Invalid: code != null
      on error Conflict: code != null
    }

    // A rating or a medical with a date. The Go auditor reads these rows.
    auth op addQualification(crewId: string, kind: string, rating: string, validUntil: datetime, issuer: string) -> Qualification {
      route: "POST /v1/crew/:crewId/qualifications"
      status: 201
      effects: store.fetch, store.insert, auth.actor, uuid.new
      errors: Unauthorized, NotFound, Invalid
      post: result.id != null
      on error Unauthorized: crewId != null
      on error NotFound: crewId != null
      on error Invalid: crewId != null
    }

    auth op getCrew(code: string) -> CrewMember {
      route: "GET /v1/crew/:code"
      status: 200
      effects: store.find, auth.actor
      errors: Unauthorized, NotFound
      post: result.id != null
      on error Unauthorized: code != null
      on error NotFound: code != null
    }

    auth op listQualifications(crewId: string) -> list<Qualification> {
      route: "GET /v1/crew/:crewId/qualifications"
      status: 200
      effects: store.find, store.fetch, auth.actor
      errors: Unauthorized, NotFound
      post: result != null
      on error Unauthorized: crewId != null
      on error NotFound: crewId != null
    }

    // The pairing comes from the crew desk over HTTP and lands in S3 whole;
    // the rotation row keeps the counts. A second rotation with the same code
    // is 409, not a silent overwrite.
    auth op createRotation(code: string, base: string, day: string, fleet: string, minCrew: int) -> RotationAck {
      route: "POST /v1/rotations"
      status: 201
      effects: store.insert, files.put, auth.actor, uuid.new, CrewDesk.pairing
      errors: Unauthorized, Invalid, Conflict, Unavailable
      post: result.id != null
      on error Unauthorized: code != null
      on error Invalid: code != null
      on error Conflict: code != null
      on error Unavailable: code != null
    }

    auth op assignCrew(rotationId: string, crewCode: string, role: string) -> AssignmentAck {
      route: "POST /v1/rotations/:rotationId/assignments"
      status: 201
      effects: store.fetch, store.find, store.insert, auth.actor, uuid.new
      errors: Unauthorized, NotFound, Conflict, Invalid
      post: result.id != null
      on error Unauthorized: rotationId != null
      on error NotFound: rotationId != null
      on error Conflict: rotationId != null
      on error Invalid: rotationId != null
    }

    // Publication is asynchronous: the door freezes the roster into an S3
    // snapshot and Go starts the legality pass. 202, not 200.
    auth op publishRotation(rotationId: string, note: string) -> RotationAck {
      route: "POST /v1/rotations/:rotationId/publish"
      status: 202
      effects: store.fetch, store.find, store.update, files.put, cache.claim,
               events.publish, auth.actor
      errors: Unauthorized, NotFound, Conflict
      post: result.id != null
      on error Unauthorized: rotationId != null
      on error NotFound: rotationId != null
      on error Conflict: rotationId != null
    }

    auth op rotation(rotationId: string) -> Rotation {
      route: "GET /v1/rotations/:rotationId"
      status: 200
      effects: store.fetch, auth.actor
      errors: Unauthorized, NotFound
      post: result.id != null
      on error Unauthorized: rotationId != null
      on error NotFound: rotationId != null
    }

    auth op listRotations() -> list<Rotation> {
      route: "GET /v1/rotations"
      status: 200
      effects: store.find, auth.actor
      errors: Unauthorized
      post: result != null
      on error Unauthorized: result != null
    }

    auth op violations(rotationId: string) -> list<LegalityCheck> {
      route: "GET /v1/rotations/:rotationId/violations"
      status: 200
      effects: store.find, store.fetch, auth.actor
      errors: Unauthorized, NotFound
      post: result != null
      on error Unauthorized: rotationId != null
      on error NotFound: rotationId != null
    }

    // Python's fatigue CSV, straight out of S3 as a file.
    auth op report(rotationId: string) -> bytes {
      route: "GET /v1/rotations/:rotationId/report"
      file: "text/csv", "fatigue.csv"
      effects: store.fetch, files.getBytes, auth.actor
      errors: Unauthorized, NotFound, Conflict
      post: result != null
      on error Unauthorized: rotationId != null
      on error NotFound: rotationId != null
      on error Conflict: rotationId != null
    }

    auth op stats() -> Stats {
      route: "GET /v1/stats"
      status: 200
      effects: store.count, store.find, store.fetch, auth.actor
      errors: Unauthorized
      post: result.rotations >= 0
      on error Unauthorized: result != null
    }

    // The last step. A blocked roster is not published anywhere; a clean one
    // is acknowledged by the crew desk and mailed to every assigned member.
    job finalize(rotationId: string, fatigueScore: int, reportKey: string, violations: int, checkedAt: string) {
      on: events.rotation_scored
      retry: 3
      effects: store.fetch, store.find, store.update, mail.send, CrewDesk.publishRoster
      errors: none
    }
  }
}

// Go owns legality. The snapshot Node wrote carries the roster and the
// qualifications; the rotation itself is read with a record verb, so the
// audit also sees a status change since the snapshot. Violations are rows,
// not a log line.
service Auditor : http {
  language: go
  uses store: sql(migrations: false)
  uses events: queue
  uses files: blob

  effects {
    allow store.fetch, store.insert, store.update,
          files.get, events.publish
  }

  contract {
    public op ping() -> { ok: bool } {
      route: "GET /v1/ping"
      status: 200
      errors: none
      post: result.ok
    }

    job audit(rotationId: string, inputKey: string, legsKey: string, requestedAt: string) {
      on: events.rotation_validate
      retry: 3
      effects: store.fetch, store.insert, store.update, files.get, events.publish
      errors: none
    }
  }
}

// Python owns fatigue. It reads the two S3 objects, writes the per-crew CSV
// and publishes the score. It declares no SQL: a second SQL service in the
// same base collides on the shared arcod_migrations ledger (#110), so the
// verdict reaches it in the message.
service Scorer : http {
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

    job fatigue(rotationId: string, inputKey: string, legsKey: string, violations: int, checkedAt: string) {
      on: events.rotation_checked
      retry: 3
      effects: files.get, files.put, events.publish
      errors: none
    }
  }
}

environment dev {
  bind store -> postgres(host: "db", port: 5432)
  bind cache -> redis(host: "queue", port: 6379)
  bind events -> redis(host: "queue", port: 6379)
  bind files -> s3(host: "s3", port: 9000)
  bind mail -> mailpit
  bind auth -> keycloak(host: "idp", import: "realm.json")
  bind uuid -> local
  bind CrewDesk -> endpoint(url: "http://host.docker.internal:9099")
  deploy docker
}

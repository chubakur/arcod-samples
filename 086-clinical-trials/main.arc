module clinical_trials @0.1.0 {
  meta {
    owner: "@genry"
    status: draft
    since: "2026-12-10"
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

// A blinded, randomized clinical trial desk. A sponsor opens a protocol with
// two arms and two sites; Node writes one allocation schedule per site into S3
// at creation. A site enrolls a subject and Go draws the next slot from that
// schedule with an atomic cross-language counter, so the arm is fixed before
// anyone can see it and the site only receives a kit number. Sites report
// ePRO diaries and adverse events; Python validates a diary and builds the
// DSMB snapshot report as CSV. Only the dsmb role can unblind a subject.
//
//   Api (Node)        the door and the only SQL/OLAP writer: trials, subjects,
//                    diaries, AEs, the DSMB report row, Mailpit letters.
//   Randomizer (Go)   consumer on randomize_requested: reads the sealed
//                     schedule from S3, takes one atomic counter slot, answers
//                     with the arm and the kit number.
//   Statistician (Python) two consumers: checks a diary window and turns the
//                     unblinded snapshot into the DSMB CSV.
//
// External systems: PostgreSQL, Redis (queue + kv), MinIO/S3, Keycloak,
// Mailpit, ClickHouse. Six, three runtimes.

error Unauthorized
error Forbidden
error NotFound
error Invalid
error Conflict

type Trial = {
  id: string,
  title: string,
  protocol: string,
  arms: list<string>,
  sites: list<string>,
  blockSize: int,
  sponsorId: string,
  sponsorEmail: email,
  dsmbEmail: email,
  status: string,
  createdAt: datetime
}

type TrialView = {
  id: string,
  title: string,
  protocol: string,
  arms: list<string>,
  sites: list<string>,
  blockSize: int,
  status: string,
  createdAt: datetime
}

type Subject = {
  id: string,
  trialId: string,
  site: string,
  code: string,
  initials: string,
  siteEmail: email,
  arm: string,
  kit: string,
  status: string,
  createdAt: datetime,
  enrolledAt: datetime?
}

// What a site may see: the kit, never the arm.
type SubjectView = {
  id: string,
  trialId: string,
  site: string,
  code: string,
  initials: string,
  kit: string,
  status: string,
  createdAt: datetime,
  enrolledAt: datetime?
}

type Diary = {
  id: string,
  trialId: string,
  subjectId: string,
  day: int,
  score: int,
  status: string,
  note: string,
  createdAt: datetime
}

type Ae = {
  id: string,
  trialId: string,
  subjectId: string,
  term: string,
  grade: int,
  serious: bool,
  status: string,
  createdAt: datetime
}

type DsmbReport = {
  id: string,
  trialId: string,
  status: string,
  subjects: int,
  armA: int,
  armB: int,
  seriousAes: int,
  diaryEntries: int,
  csvKey: string,
  createdAt: datetime
}

type EnrollmentEvent = {
  trialId: string,
  subjectId: string,
  site: string,
  arm: string,
  occurredAt: datetime
}

type DiaryEvent = {
  trialId: string,
  subjectId: string,
  day: int,
  score: int,
  outcome: string,
  occurredAt: datetime
}

type AeEvent = {
  trialId: string,
  subjectId: string,
  grade: int,
  serious: bool,
  term: string,
  occurredAt: datetime
}

type SubjectList = { items: list<SubjectView>, total: int }
type Unblinded = { subjectId: string, arm: string, kit: string }
type DiaryAck = { id: string, status: string }
type AeAck = { id: string, grade: int, serious: bool, status: string }
type DsmbAck = { id: string, status: string }
type Analytics = {
  trialId: string,
  enrolled: int,
  armA: int,
  armB: int,
  diaries: int,
  aes: int,
  seriousAes: int
}
type TrialStats = { subjects: int, enrolled: int, diaries: int, aes: int, seriousAes: int }
type Ack = { ok: bool }

service Api : http {
  uses store: sql
  uses events: queue
  uses files: blob
  uses mail: mail
  uses auth: identity
  uses analytics: olap(orderBy: "occurredAt", ttl: 3650d)
  uses uuid: ids

  roles: sponsor, site, dsmb

  effects {
    allow store.insert, store.fetch, store.find, store.count,
          store.update, store.aggregate,
          events.publish,
          files.put,
          mail.send, auth.actor, uuid.new,
          analytics.append, analytics.select
    deny net, fs, exec
  }

  rules {
    unique Subject.(trialId, code)
    index Subject.trialId
    index Diary.subjectId
    index Ae.subjectId
    index Ae.trialId
  }

  contract {
    public op ping() -> { ok: bool } {
      route: "GET /v1/ping"
      status: 200
      errors: none
      post: result.ok
    }

    // The sponsor opens the protocol. The allocation schedule for every site is
    // written to S3 here, before the first subject exists: the site never sees
    // it, and Go only ever reads one slot.
    auth op createTrial(title: string, protocol: string, arms: list<string>, sites: list<string>, blockSize: int, dsmbEmail: email) -> TrialView {
      route: "POST /v1/trials"
      roles: sponsor
      status: 201
      effects: store.insert, files.put, auth.actor, uuid.new
      errors: Unauthorized, Forbidden, Invalid
      post: result.id != null
      on error Unauthorized: title != null
      on error Forbidden: title != null
      on error Invalid: arms != null
    }

    // A site enrolls a subject. The row starts as screening; the arm arrives
    // from Go through the queue. A repeated code at the same trial is 409.
    auth op enrollSubject(trialId: string, site: string, code: string, initials: string) -> SubjectView {
      route: "POST /v1/trials/:trialId/subjects"
      roles: site
      status: 201
      effects: store.fetch, store.insert, events.publish, auth.actor, uuid.new
      errors: Unauthorized, Forbidden, NotFound, Invalid, Conflict
      post: result.id != null
      on error Unauthorized: trialId != null
      on error Forbidden: trialId != null
      on error NotFound: trialId != null
      on error Invalid: code != null
      on error Conflict: code != null
    }

    // Sites and the sponsor read the blinded view.
    auth op subject(subjectId: string) -> SubjectView {
      route: "GET /v1/subjects/:subjectId"
      status: 200
      effects: store.fetch, auth.actor
      errors: Unauthorized, NotFound, Forbidden
      post: result.id != null
      on error Unauthorized: subjectId != null
      on error NotFound: subjectId != null
      on error Forbidden: subjectId != null
    }

    // The only door to the arm. A site token is 403 even for its own subject.
    auth op unblind(subjectId: string) -> Unblinded {
      route: "GET /v1/subjects/:subjectId/unblind"
      roles: dsmb
      status: 200
      effects: store.fetch, auth.actor
      errors: Unauthorized, NotFound, Forbidden
      post: result.subjectId != null
      on error Unauthorized: subjectId != null
      on error NotFound: subjectId != null
      on error Forbidden: subjectId != null
    }

    auth op trialSubjects(trialId: string) -> SubjectList {
      route: "GET /v1/trials/:trialId/subjects"
      roles: sponsor
      status: 200
      effects: store.find, store.count, auth.actor
      errors: Unauthorized, Forbidden, NotFound
      post: result.total >= 0
      on error Unauthorized: trialId != null
      on error Forbidden: trialId != null
      on error NotFound: trialId != null
    }

    // An ePRO diary entry. Python decides whether it lands inside the window;
    // the request only records what the patient sent.
    auth op recordDiary(subjectId: string, day: int, score: int) -> DiaryAck {
      route: "POST /v1/subjects/:subjectId/diary"
      roles: site
      status: 201
      effects: store.fetch, store.insert, events.publish, auth.actor, uuid.new
      errors: Unauthorized, Forbidden, NotFound, Invalid
      post: result.id != null
      on error Unauthorized: subjectId != null
      on error Forbidden: subjectId != null
      on error NotFound: subjectId != null
      on error Invalid: day != null
    }

    // An adverse event. Grade 3+ is serious: it mails the sponsor and the DSMB
    // desk, and the row keeps the grade the site reported.
    auth op reportAe(subjectId: string, term: string, grade: int, expected: bool) -> AeAck {
      route: "POST /v1/subjects/:subjectId/ae"
      roles: site
      status: 201
      effects: store.fetch, store.insert, mail.send, events.publish,
               auth.actor, uuid.new, analytics.append
      errors: Unauthorized, Forbidden, NotFound, Invalid
      post: result.id != null
      on error Unauthorized: subjectId != null
      on error Forbidden: subjectId != null
      on error NotFound: subjectId != null
      on error Invalid: grade != null
    }

    // The sponsor asks for the DSMB pack. Node freezes an unblinded snapshot in
    // S3; Python turns it into CSV; the report row carries only the counters.
    auth op createDsmb(trialId: string) -> DsmbAck {
      route: "POST /v1/trials/:trialId/dsmb"
      roles: sponsor
      status: 202
      effects: store.fetch, store.find, store.insert, files.put,
               events.publish, auth.actor, uuid.new
      errors: Unauthorized, Forbidden, NotFound, Conflict
      post: result.id != null
      on error Unauthorized: trialId != null
      on error Forbidden: trialId != null
      on error NotFound: trialId != null
      on error Conflict: trialId != null
    }

    auth op dsmbReport(reportId: string) -> DsmbReport {
      route: "GET /v1/dsmb/:reportId"
      roles: dsmb
      status: 200
      effects: store.fetch, auth.actor
      errors: Unauthorized, NotFound, Forbidden
      post: result.id != null
      on error Unauthorized: reportId != null
      on error NotFound: reportId != null
      on error Forbidden: reportId != null
    }

    // ClickHouse, not the SQL rows: enrollment by arm, diaries, AEs.
    auth op analytics(trialId: string) -> Analytics {
      route: "GET /v1/trials/:trialId/analytics"
      roles: sponsor
      status: 200
      effects: analytics.select, auth.actor
      errors: Unauthorized, Forbidden, NotFound
      post: result.trialId != null
      on error Unauthorized: trialId != null
      on error Forbidden: trialId != null
      on error NotFound: trialId != null
    }

    auth op stats(trialId: string) -> TrialStats {
      route: "GET /v1/trials/:trialId/stats"
      roles: sponsor
      status: 200
      effects: store.count, store.aggregate, auth.actor
      errors: Unauthorized, Forbidden, NotFound
      post: result.subjects >= 0
      on error Unauthorized: trialId != null
      on error Forbidden: trialId != null
      on error NotFound: trialId != null
    }

    // Go answered the draw. The subject becomes enrolled here, once.
    job applyRandomized(subjectId: string, arm: string, kit: string) {
      on: events.randomized
      retry: 3
      effects: store.fetch, store.update, mail.send, analytics.append
      errors: none
    }

    // Python's verdict on the diary window.
    job applyDiary(diaryId: string, outcome: string, note: string) {
      on: events.diary_checked
      retry: 3
      effects: store.fetch, store.update, analytics.append
      errors: none
    }

    // Python's DSMB pack. The CSV is stored, the counters are compared with the
    // snapshot, and the DSMB desk gets the letter.
    job applyDsmb(reportId: string, csv: string, enrolled: int, armA: int, armB: int, seriousAes: int, diaryEntries: int) {
      on: events.dsmb_ready
      retry: 3
      effects: store.fetch, store.update, files.put, mail.send
      errors: none
    }
  }
}

// Go owns no table. The schedule is a sealed S3 object; the counter is the one
// atomic thing the draw needs, and it is the same raw Redis key in every
// language. The arm is published once, with the kit number.
service Randomizer : http {
  language: go
  uses events: queue
  uses files: blob
  uses cache: kv

  effects {
    allow files.getBytes, events.publish, cache.counter
  }

  contract {
    public op ping() -> { ok: bool } {
      route: "GET /v1/ping"
      status: 200
      errors: none
      post: result.ok
    }

    job randomize(subjectId: string, trialId: string, site: string, scheduleKey: string) {
      on: events.randomize_requested
      retry: 3
      effects: files.getBytes, events.publish, cache.counter
      errors: none
    }
  }
}

// Python is the blinded statistician: it never touches SQL, and it reads the
// snapshot Node froze. A diary outside the 14-day window is flagged, not lost.
service Statistician : http {
  language: python
  uses events: queue
  uses files: blob

  effects {
    allow files.get, events.publish
  }

  contract {
    public op ping() -> { ok: bool } {
      route: "GET /v1/ping"
      status: 200
      errors: none
      post: result.ok
    }

    job checkDiary(diaryId: string, day: int, score: int) {
      on: events.diary_received
      retry: 3
      effects: events.publish
      errors: none
    }

    job buildDsmb(reportId: string, snapshotKey: string) {
      on: events.dsmb_requested
      retry: 3
      effects: files.get, events.publish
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
  deploy docker
}

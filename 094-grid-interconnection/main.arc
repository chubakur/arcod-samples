module gridinterconnection @0.1.0 {
  meta {
    owner: "@genry"
    status: draft
    since: "2026-12-15"
  }
}

use capability arcod.std.sql @1
use capability arcod.std.queue @1
use capability arcod.std.blob @1
use capability arcod.std.mail @1
use capability arcod.std.identity @1
use capability arcod.std.olap @1
use capability arcod.std.ids @1

// Interconnection queue of a grid operator: a generator (solar, wind, storage,
// gas) files an application against a feeder. Node freezes a grid snapshot into
// S3 and enqueues the request. Go CapacityChecker reads the snapshot, checks
// headroom and voltage compatibility, writes a capacity verdict and publishes
// capacity_checked. Node rejects an infeasible request by email or moves it to
// capacity_ok. An engineer opens a cluster study for a substation; Python
// ClusterStudy reads the cluster snapshot, computes the network upgrade cost and
// allocates it between members by MW (largest remainder), writes JSON + CSV.
// Node finalises: calls the ISO mock once, updates each application, emails the
// applicants and writes a GridMetric to ClickHouse.
//
//   Api (Node)          door and only SQL writer: feeders, applications,
//                       studies; snapshots and reports in S3; jobs applyCapacity
//                       and finalizeStudy.
//   CapacityChecker(Go) consumer on application_queued: capacity/voltage check.
//   ClusterStudy(Python) consumer on cluster_ready: upgrade cost and allocation.
//
// External systems: PostgreSQL, Redis (queue), MinIO/S3, Keycloak, Mailpit,
// ClickHouse and the ISO mock. Seven.

error Unauthorized status 401
error Forbidden status 403
error NotFound status 404
error Invalid status 400
error Conflict status 409
error Unavailable status 503

type Feeder = {
  id: string,
  code: string,
  substation: string,
  voltageKv: int,
  capacityMw: int,
  loadMw: int,
  state: string,
  createdAt: datetime
}

type FeederView = {
  id: string,
  code: string,
  substation: string,
  voltageKv: int,
  capacityMw: int,
  loadMw: int,
  state: string,
  createdAt: datetime
}

type Application = {
  id: string,
  applicantEmail: email,
  applicantName: string,
  feederId: string,
  feederCode: string,
  substation: string,
  technology: string,
  capacityMw: int,
  state: string,
  capacityFeasible: bool,
  headroomMw: int,
  constraints: string,
  studyId: string,
  allocatedCostCents: int,
  isoRef: string,
  createdAt: datetime,
  updatedAt: datetime
}

type ApplicationView = {
  id: string,
  applicantEmail: email,
  applicantName: string,
  feederId: string,
  feederCode: string,
  substation: string,
  technology: string,
  capacityMw: int,
  state: string,
  capacityFeasible: bool,
  headroomMw: int,
  constraints: string,
  studyId: string,
  allocatedCostCents: int,
  isoRef: string,
  createdAt: datetime,
  updatedAt: datetime
}

type Study = {
  id: string,
  substation: string,
  state: string,
  members: int,
  totalMw: int,
  upgradeCostCents: int,
  isoRef: string,
  createdAt: datetime,
  updatedAt: datetime
}

type StudyView = {
  id: string,
  substation: string,
  state: string,
  members: int,
  totalMw: int,
  upgradeCostCents: int,
  isoRef: string,
  createdAt: datetime,
  updatedAt: datetime
}

type GridMetric = {
  id: string,
  studyId: string,
  substation: string,
  members: int,
  totalMw: int,
  upgradeCostCents: int,
  approved: bool,
  at: datetime
}

type Board = {
  feeders: int,
  applications: int,
  studies: int,
  approved: int,
  rejected: int,
  studying: int,
  totalMw: int,
  totalAllocatedCents: int,
  metrics: int
}

type IsoRequest = {
  studyId: string,
  substation: string,
  totalMw: int,
  upgradeCostCents: int
}

type IsoReply = {
  approved: bool,
  reference: string,
  reason: string
}

external service ISO : http {
  contract {
    op approve(request: IsoRequest) -> IsoReply {
      route: "POST /v1/approve"
    }
  }
}

service Api : http {
  uses store: sql
  uses events: queue
  uses files: blob
  uses mail: mail
  uses auth: identity
  uses analytics: olap(orderBy: "at")
  uses uuid: ids

  roles: applicant, engineer, regulator

  effects {
    allow store.insert, store.fetch, store.find, store.update, store.count,
          store.aggregate,
          events.publish, files.get, files.getBytes, files.put,
          mail.send, auth.actor, analytics.select, analytics.append, uuid.new,
          ISO.approve
    deny net, fs, exec
  }

  rules {
    unique Feeder.code
    index Application.feederId
    index Application.substation
    index Application.studyId
  }

  contract {
    public op ping() -> { ok: bool } {
      route: "GET /v1/ping"
      status: 200
      errors: none
      post: result.ok
    }

    auth op createFeeder(code: string, substation: string, voltageKv: int,
                         capacityMw: int, loadMw: int) -> FeederView {
      route: "POST /v1/feeders"
      roles: engineer
      status: 201
      effects: store.insert, store.find, auth.actor, uuid.new
      errors: Unauthorized, Forbidden, Invalid, Conflict
      post: result.id != null
      on error Unauthorized: code != null
      on error Forbidden: code != null
      on error Invalid: code != null
      on error Conflict: code != null
    }

    auth op feeder(feederId: string) -> FeederView {
      route: "GET /v1/feeders/:feederId"
      roles: applicant, engineer, regulator
      status: 200
      effects: store.fetch, auth.actor
      errors: Unauthorized, Forbidden, NotFound
      post: result.id != null
      on error Unauthorized: feederId != null
      on error Forbidden: feederId != null
      on error NotFound: feederId != null
    }

    auth op submitApplication(feederId: string, applicantName: string,
                              technology: string, capacityMw: int) -> ApplicationView {
      route: "POST /v1/feeders/:feederId/applications"
      roles: applicant
      status: 201
      effects: store.fetch, store.find, store.insert, files.put,
              events.publish, auth.actor, uuid.new
      errors: Unauthorized, Forbidden, NotFound, Invalid, Conflict
      post: result.id != null
      on error Unauthorized: feederId != null
      on error Forbidden: feederId != null
      on error NotFound: feederId != null
      on error Invalid: feederId != null
      on error Conflict: feederId != null
    }

    auth op application(applicationId: string) -> ApplicationView {
      route: "GET /v1/applications/:applicationId"
      roles: applicant, engineer, regulator
      status: 200
      effects: store.fetch, auth.actor
      errors: Unauthorized, Forbidden, NotFound
      post: result.id != null
      on error Unauthorized: applicationId != null
      on error Forbidden: applicationId != null
      on error NotFound: applicationId != null
    }

    auth op startStudy(substation: string) -> StudyView {
      route: "POST /v1/studies"
      roles: engineer
      status: 201
      effects: store.find, store.insert, store.update, files.put,
              events.publish, auth.actor, uuid.new
      errors: Unauthorized, Forbidden, Invalid, Conflict
      post: result.id != null
      on error Unauthorized: substation != null
      on error Forbidden: substation != null
      on error Invalid: substation != null
      on error Conflict: substation != null
    }

    auth op study(studyId: string) -> StudyView {
      route: "GET /v1/studies/:studyId"
      roles: engineer, regulator
      status: 200
      effects: store.fetch, auth.actor
      errors: Unauthorized, Forbidden, NotFound
      post: result.id != null
      on error Unauthorized: studyId != null
      on error Forbidden: studyId != null
      on error NotFound: studyId != null
    }

    auth op studyCsv(studyId: string) -> bytes {
      route: "GET /v1/studies/:studyId/allocation.csv"
      roles: engineer, regulator
      file: "text/csv", "allocation.csv"
      effects: store.fetch, files.getBytes, auth.actor
      errors: Unauthorized, Forbidden, NotFound
      post: result != null
      on error Unauthorized: studyId != null
      on error Forbidden: studyId != null
      on error NotFound: studyId != null
    }

    auth op board() -> Board {
      route: "GET /v1/board"
      roles: engineer, regulator
      status: 200
      effects: store.count, store.aggregate, analytics.select, auth.actor
      errors: Unauthorized, Forbidden
      post: result.applications >= 0
      on error Unauthorized: result != null
      on error Forbidden: result != null
    }

    job applyCapacity(applicationId: string, capacityKey: string, feasible: int,
                      headroomMw: int, constraints: string) {
      on: events.capacity_checked
      retry: 3
      effects: store.fetch, store.update, mail.send
      errors: none
    }

    job finalizeStudy(studyId: string, resultKey: string, csvKey: string) {
      on: events.study_done
      retry: 3
      effects: store.fetch, store.find, store.update, files.get,
              mail.send, analytics.append, ISO.approve
      errors: none
    }
  }
}

// Go CapacityChecker owns no table: reads the grid snapshot from S3,
// subtracts already enqueued MW, checks headroom and wind voltage, writes
// capacity/<id>.json and publishes capacity_checked.
service CapacityChecker : http {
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

    job checkCapacity(applicationId: string, gridKey: string, feederId: string,
                      requestedAt: string) {
      on: events.application_queued
      retry: 3
      effects: events.publish, files.get, files.put
      errors: none
    }
  }
}

// Python ClusterStudy owns no table: reads the cluster snapshot, computes the
// upgrade cost and splits it by MW with largest remainders, writes result JSON
// and allocation CSV, publishes study_done.
service ClusterStudy : http {
  language: python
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

    job studyCluster(studyId: string, substation: string, clusterKey: string) {
      on: events.cluster_ready
      retry: 3
      effects: events.publish, files.get, files.put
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
  bind analytics -> clickhouse(host: "olap", port: 8123)
  bind uuid -> local
  bind ISO -> endpoint(url: "http://services:9097")
  deploy docker
}

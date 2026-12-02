module flag_forge @0.1.0 {
  meta {
    owner: "@genry"
    status: "draft"
    since: "2026-12-02"
  }
}

use capability arcod.std.sql @1
use capability arcod.std.kv @1
use capability arcod.std.queue @1
use capability arcod.std.blob @1
use capability arcod.std.olap @1
use capability arcod.std.mail @1
use capability arcod.std.identity @1
use capability arcod.std.ids @1

// FlagForge: a feature-flag and experiment control plane.
//
//   Control (Node)  owns Postgres (flags, variants, rules, experiments),
//                   publishes the flag snapshot into Redis kv, consumes the
//                   raw telemetry into ClickHouse and concludes experiments
//                   with a CSV report in S3 and a letter through Mailpit.
//   Edge (Go)       is the hot path: one Redis read of the snapshot, weighted
//                   bucketing, a rule match, an exposure event to the queue.
//   Stats (Python)  consumes exposures and conversions, keeps the running
//                   tallies in Redis kv and computes a two-proportion z-test.
//
// The Python service never touches Postgres: it owns the live tally, the
// Node control plane owns the durable rows. That split keeps one SQL writer
// (the migration race of two SQL services is #89) while the three languages
// still share one Redis wire.

type Flag = {
  id: string,
  key: string,
  name: string,
  ownerId: string,
  ownerEmail: email,
  rollout: int,
  salt: string,
  state: string,
  version: int,
  updatedAt: datetime,
  createdAt: datetime
}

type Variant = {
  id: string,
  flagId: string,
  name: string,
  weight: int,
  control: bool,
  createdAt: datetime
}

type Rule = {
  id: string,
  flagId: string,
  priority: int,
  attribute: string,
  value: string,
  variantName: string,
  createdAt: datetime
}

type Experiment = {
  id: string,
  flagId: string,
  flagKey: string,
  name: string,
  metric: string,
  ownerEmail: email,
  state: string,
  minExposures: int,
  winner: string,
  reportKey: string,
  startedAt: datetime,
  concludedAt: datetime?
}

// One raw exposure or conversion. ClickHouse is append-only: the row is the
// audit trail, the live tally is in Redis and the report is derived from it.
type Telemetry = {
  id: string,
  kind: string,
  experimentId: string,
  flagKey: string,
  variant: string,
  subjectId: string,
  at: string
}

type VariantStat = {
  variant: string,
  exposures: int,
  conversions: int,
  rate: float,
  zscore: float,
  control: bool
}

type StatsView = {
  experimentId: string,
  variants: list<VariantStat>,
  totalExposures: int,
  totalConversions: int,
  leader: string,
  significant: bool
}

type Decision = {
  key: string,
  enabled: bool,
  variant: string,
  reason: string,
  version: int,
  experimentId: string,
  bucket: int
}

type FlagDetail = {
  flag: Flag,
  variants: list<Variant>,
  rules: list<Rule>
}

type ExperimentDetail = {
  experiment: Experiment,
  variants: list<Variant>
}

type ConversionAck = {
  accepted: bool
}

type TelemetryCounts = {
  experimentId: string,
  exposures: int,
  conversions: int,
  total: int
}

// The Python tally is reached over HTTP, not through Redis: the conclusion
// needs the computed z-test, and the same route is what an operator reads.
external service StatsApi : http {
  contract {
    op summary(experimentId: string) -> StatsView {
      route: "GET /v1/summary/:experimentId"
    }
  }
}

error Unauthorized
error Invalid
error NotFound
error Forbidden
error Conflict
error Unavailable

service Api : http {
  uses store: sql(ttl: 31536000s)
  uses cache: kv
  uses events: queue
  uses files: blob
  uses analytics: olap(orderBy: "at", ttl: 365d)
  uses mail: mail
  uses auth: identity
  uses uuid: ids

  effects {
    allow store.insert, store.fetch, store.find, store.update, store.count,
          cache.get, cache.set,
          events.publish,
          files.putBytes, files.getBytes,
          analytics.append, analytics.select,
          mail.send, auth.actor, uuid.new,
          StatsApi.summary
    deny net, fs, exec
  }

  rules {
    unique Flag.key
    unique Variant.(flagId, name)
    index Variant.flagId
    index Rule.flagId
    index Experiment.flagId
  }

  contract {
    auth op createFlag(key: string, name: string, ownerEmail: email) -> FlagDetail {
      route: "POST /v1/flags"
      status: 201
      errors: Unauthorized, Invalid, Conflict
      post: result.flag.id != null
      on error Unauthorized: key != null
      on error Invalid: key != null
      on error Conflict: key != null
    }

    auth op addVariant(flagId: string, name: string, weight: int) -> Variant {
      route: "POST /v1/flags/:flagId/variants"
      status: 201
      errors: Unauthorized, Invalid, NotFound, Forbidden, Conflict
      post: result.id != null
      on error Unauthorized: flagId != null
      on error Invalid: weight != null
      on error NotFound: flagId != null
      on error Forbidden: flagId != null
      on error Conflict: name != null
    }

    auth op addRule(flagId: string, priority: int, attribute: string, value: string, variantName: string) -> Rule {
      route: "POST /v1/flags/:flagId/rules"
      status: 201
      errors: Unauthorized, Invalid, NotFound, Forbidden
      post: result.id != null
      on error Unauthorized: flagId != null
      on error Invalid: variantName != null
      on error NotFound: flagId != null
      on error Forbidden: flagId != null
    }

    // Publishing is the only way a flag reaches the edge: the snapshot is
    // written as one JSON string at one Redis key, so the Go service reads
    // the same bytes the Node service wrote.
    auth op publish(flagId: string) -> FlagDetail {
      route: "POST /v1/flags/:flagId/publish"
      status: 200
      errors: Unauthorized, Invalid, NotFound, Forbidden
      post: result.flag.version >= 1
      on error Unauthorized: flagId != null
      on error Invalid: flagId != null
      on error NotFound: flagId != null
      on error Forbidden: flagId != null
    }

    auth op flag(flagKey: string) -> FlagDetail {
      route: "GET /v1/flags/:flagKey"
      status: 200
      errors: Unauthorized, NotFound, Forbidden
      post: result.flag.key != null
      on error Unauthorized: flagKey != null
      on error NotFound: flagKey != null
      on error Forbidden: flagKey != null
    }

    auth op startExperiment(flagId: string, name: string, metric: string, minExposures: int) -> Experiment {
      route: "POST /v1/flags/:flagId/experiments"
      status: 201
      errors: Unauthorized, Invalid, NotFound, Forbidden, Conflict
      post: result.id != null
      on error Unauthorized: flagId != null
      on error Invalid: minExposures != null
      on error NotFound: flagId != null
      on error Forbidden: flagId != null
      on error Conflict: flagId != null
    }

    // Public: a client reports the conversion it observed. The variant is
    // the one the edge returned, and only a running experiment counts.
    public op trackConversion(experimentId: string, subjectId: string, variant: string) -> ConversionAck {
      route: "POST /v1/experiments/:experimentId/conversions"
      status: 200
      errors: Invalid, NotFound, Conflict
      post: result.accepted != null
      on error Invalid: subjectId != null
      on error NotFound: experimentId != null
      on error Conflict: variant != null
    }

    auth op experiment(experimentId: string) -> ExperimentDetail {
      route: "GET /v1/experiments/:experimentId"
      status: 200
      errors: Unauthorized, NotFound, Forbidden
      post: result.experiment.id != null
      on error Unauthorized: experimentId != null
      on error NotFound: experimentId != null
      on error Forbidden: experimentId != null
    }

    // What the archive consumer actually wrote to ClickHouse.
    auth op telemetry(experimentId: string) -> TelemetryCounts {
      route: "GET /v1/experiments/:experimentId/telemetry"
      status: 200
      errors: Unauthorized, NotFound, Forbidden
      post: result.experimentId != null
      on error Unauthorized: experimentId != null
      on error NotFound: experimentId != null
      on error Forbidden: experimentId != null
    }

    // Concluding is asynchronous: the op marks the experiment and publishes
    // the job; the job reads the Python statistics, writes the report and
    // mails the owner.
    auth op conclude(experimentId: string) -> Experiment {
      route: "POST /v1/experiments/:experimentId/conclude"
      status: 200
      errors: Unauthorized, NotFound, Forbidden, Conflict
      post: result.state != null
      on error Unauthorized: experimentId != null
      on error NotFound: experimentId != null
      on error Forbidden: experimentId != null
      on error Conflict: experimentId != null
    }

    auth op report(experimentId: string) -> bytes {
      route: "GET /v1/experiments/:experimentId/report"
      status: 200
      errors: Unauthorized, NotFound, Forbidden, Unavailable
      file: "text/csv; charset=utf-8", "report.csv"
      post: result != null
      on error Unauthorized: experimentId != null
      on error NotFound: experimentId != null
      on error Forbidden: experimentId != null
      on error Unavailable: experimentId != null
    }

    job archive(kind: string, experimentId: string, flagKey: string, variant: string, subjectId: string, at: string) {
      on: events.telemetry
      retry: 3
      effects: analytics.append, uuid.new
      errors: none
    }

    job finish(experimentId: string) {
      on: events.conclude
      retry: 3
      effects: store.fetch, store.update, files.putBytes, mail.send, StatsApi.summary
      errors: none
    }
  }
}

// The hot path. It holds no durable row: the snapshot is the contract, and
// every decision leaves an exposure message behind for the other two runtimes.
service Edge : http {
  language: go
  uses cache: kv
  uses events: queue

  effects {
    allow cache.get, cache.counter, events.publish
  }

  contract {
    public op ping() -> { ok: bool } {
      route: "GET /v1/ping"
      status: 200
      errors: none
      post: result.ok
    }

    public op evaluate(key: string, subjectId: string, plan: string) -> Decision {
      route: "GET /v1/evaluate"
      status: 200
      errors: Invalid, NotFound
      post: result.key != null
      on error Invalid: key != null
      on error NotFound: key != null
    }
  }
}

// The tally. It is the only writer of the aggregate keys the conclusion reads,
// so a single consumer makes the read-modify-write safe without a lease.
service Stats : http {
  language: python
  uses journal: kv
  uses events: queue

  effects {
    allow journal.get, journal.set, journal.has, events.publish
  }

  contract {
    public op ping() -> { ok: bool } {
      route: "GET /v1/ping"
      status: 200
      errors: none
      post: result.ok
    }

    public op summary(experimentId: string) -> StatsView {
      route: "GET /v1/summary/:experimentId"
      status: 200
      errors: none
      post: result.experimentId != null
    }

    job tally(kind: string, experimentId: string, flagKey: string, variant: string, subjectId: string, at: string) {
      on: events.exposures
      retry: 3
      effects: journal.get, journal.set, journal.has, events.publish
      errors: none
    }
  }
}

environment dev {
  bind store -> postgres(host: "db", port: 5432)
  bind cache -> redis(host: "queue", port: 6379)
  bind events -> redis(host: "queue", port: 6379)
  bind journal -> redis(host: "queue", port: 6379)
  bind files -> s3(host: "s3", port: 9000)
  bind analytics -> clickhouse
  bind mail -> mailpit
  bind auth -> keycloak(host: "idp", import: "realm.json")
  bind uuid -> local
  bind StatsApi -> endpoint(url: "http://service-stats:3000")
  deploy docker
}

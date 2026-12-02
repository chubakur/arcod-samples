module incident_command @0.1.0 {
  meta {
    owner: "@genry"
    status: draft
    since: "2026-12-02"
  }
}

use capability arcod.std.sql @1
use capability arcod.std.kv @1
use capability arcod.std.blob @1
use capability arcod.std.stream @1
use capability arcod.std.queue @1
use capability arcod.std.olap @1
use capability arcod.std.llm @1
use capability arcod.std.endpoint @1
use capability arcod.std.mail @1
use capability arcod.std.identity @1
use capability arcod.std.hash @1
use capability arcod.std.ids @1

// IncidentCommand: the desk that turns an alert storm into one incident, one
// timeline and one postmortem.
//
//   Api (Node)      the only public door: service tokens (hash/verify), the
//                   alert webhook, the incident state machine's public side,
//                   evidence in S3, the live timeline over websocket, the
//                   pager and the letters, the ClickHouse rows, the LLM draft.
//   Ledger (Python) the system of record: it owns Postgres and is the only SQL
//                   writer, so the two-migration race (#89) has no second
//                   writer. Acks and resolutions are conditional updates.
//   Edge (Go)       the storm valve: it dedups a fingerprint in Redis before
//                   anything reaches Postgres, and lets one alert in three
//                   through so a rolling storm is still visible.
//
// Three runtimes, seven external systems (Postgres, Redis, S3, ClickHouse,
// Keycloak, Mailpit, a pager) and four consumers: the Go dedup, the Node
// incident writer, the Node escalation timer and the Node evidence sealer.

type ServiceRec = {
  id: string,
  name: string,
  slug: string,
  tier: int,
  team: string,
  oncallEmail: email,
  tokenHash: string,
  createdAt: string
}

// The ledger row without the secret: a token hash never leaves Postgres.
type ServiceView = {
  id: string,
  name: string,
  slug: string,
  tier: int,
  team: string,
  oncallEmail: email,
  createdAt: string
}

// One incident per fingerprint while it is open. Times are epoch seconds: the
// kits disagree on datetime arithmetic, and subtraction must not be a body's
// private guess.
type Incident = {
  id: string,
  serviceId: string,
  fingerprint: string,
  title: string,
  severity: string,
  status: string,
  alerts: int,
  commanderId: string,
  commanderEmail: email,
  openedAt: string,
  ackedAt: string,
  resolvedAt: string,
  mttaSeconds: int,
  mttrSeconds: int
}

type TimelineEntry = {
  id: string,
  incidentId: string,
  kind: string,
  actorId: string,
  actorEmail: email,
  text: string,
  at: string
}

type Evidence = {
  id: string,
  incidentId: string,
  key: string,
  name: string,
  size: int,
  prev: string,
  sha256: string,
  chain: string,
  // Empty until the sealer writes the hash: a timestamp, not a bool, because
  // the Python sql driver writes a bool as smallint and Postgres refuses that
  // into a BOOLEAN column (filed against the kit).
  sealedAt: string,
  createdAt: string
}

type IncidentView = {
  incident: Incident,
  timeline: list<TimelineEntry>,
  evidence: list<Evidence>
}

type OpenResult = {
  incident: Incident,
  created: bool
}

type ServiceToken = {
  service: ServiceView,
  token: string
}

type AlertAccepted = {
  accepted: bool,
  alertId: string,
  fingerprint: string
}

type SealCheck = {
  ok: bool,
  stored: string,
  fresh: string,
  chain: string
}

type Postmortem = {
  key: string,
  model: string,
  draft: string,
  bytes: int
}

type Similar = {
  incidentId: string,
  title: string,
  score: float
}

type RuleCount = {
  rule: string,
  alerts: int
}

type ServiceCounters = {
  opened: int,
  resolved: int,
  mttrSeconds: int
}

type ServiceStats = {
  serviceId: string,
  opened: int,
  alerts: int,
  resolved: int,
  mttrSeconds: int,
  byRule: list<RuleCount>
}

// One row per accepted alert. append is at-least-once, so every count in a
// report is distinct by id.
type AlertEvent = {
  id: string,
  incidentId: string,
  serviceId: string,
  rule: string,
  severity: string,
  source: string,
  ts: datetime
}

// The internal contract of the Python ledger: it is not published, only the
// Node API reaches it, and only from inside the compose network.
external service LedgerApi : http {
  contract {
    op serviceBySlug(slug: string) -> ServiceRec {
      route: "GET /v1/services/by-slug/:slug"
    }
    op service(serviceId: string) -> ServiceRec {
      route: "GET /v1/services/:serviceId"
    }
    op serviceStats(serviceId: string) -> ServiceCounters {
      route: "GET /v1/services/:serviceId/counters"
    }
    op registerService(name: string, slug: string, tier: int, team: string, oncallEmail: email, tokenHash: string) -> ServiceView {
      route: "POST /v1/services"
    }
    op listServices() -> list<ServiceView> {
      route: "GET /v1/services"
    }
    op openOrAttach(serviceId: string, fingerprint: string, title: string, severity: string, commanderId: string, commanderEmail: email) -> OpenResult {
      route: "POST /v1/incidents"
    }
    op incident(incidentId: string) -> Incident {
      route: "GET /v1/incidents/:incidentId"
    }
    op attachAlert(incidentId: string) -> Incident {
      route: "POST /v1/incidents/:incidentId/alerts"
    }
    op ack(incidentId: string, actorId: string, actorEmail: email, mttaSeconds: int) -> Incident {
      route: "POST /v1/incidents/:incidentId/ack"
    }
    op resolve(incidentId: string, actorId: string, actorEmail: email, mttrSeconds: int) -> Incident {
      route: "POST /v1/incidents/:incidentId/resolve"
    }
    op timeline(incidentId: string) -> list<TimelineEntry> {
      route: "GET /v1/incidents/:incidentId/timeline"
    }
    op addEntry(incidentId: string, kind: string, actorId: string, actorEmail: email, text: string) -> TimelineEntry {
      route: "POST /v1/incidents/:incidentId/timeline"
    }
    op addEvidence(incidentId: string, key: string, name: string, size: int) -> Evidence {
      route: "POST /v1/incidents/:incidentId/evidence"
    }
    op setSeal(evidenceId: string, prev: string, sha256: string, chain: string) -> Evidence {
      route: "POST /v1/evidence/:evidenceId/seal"
    }
    op evidence(evidenceId: string) -> Evidence {
      route: "GET /v1/evidence/:evidenceId"
    }
    op listEvidence(incidentId: string) -> list<Evidence> {
      route: "GET /v1/incidents/:incidentId/evidence"
    }
    op listOpen(serviceId: string) -> list<Incident> {
      route: "GET /v1/services/:serviceId/incidents"
    }
  }
}

error Unauthorized
error Forbidden
error Invalid
error NotFound
error Conflict
error Unavailable

// The public door. It owns no table: every row is the ledger's, and the
// asynchronous work is in jobs.
service Api : http {
  uses limits: kv
  uses files: blob
  uses live: stream
  uses events: queue
  uses lake: olap(orderBy: "ts", ttl: 180d)
  uses assistant: llm
  uses pager: endpoint
  uses post: mail
  uses auth: identity
  uses signer: hash
  uses uuid: ids

  effects {
    allow limits.counter,
          files.put, files.get, files.putBytes, files.getBytes,
          live.publish,
          events.publish, events.publishLater, events.dead,
          lake.append, lake.select,
          assistant.chat, assistant.embed,
          pager.call, post.send,
          auth.actor, signer.hash, signer.verify, uuid.new,
          LedgerApi.serviceBySlug, LedgerApi.service, LedgerApi.serviceStats,
          LedgerApi.registerService, LedgerApi.listServices,
          LedgerApi.openOrAttach, LedgerApi.incident, LedgerApi.attachAlert,
          LedgerApi.ack, LedgerApi.resolve,
          LedgerApi.timeline, LedgerApi.addEntry,
          LedgerApi.addEvidence, LedgerApi.setSeal, LedgerApi.evidence,
          LedgerApi.listEvidence, LedgerApi.listOpen
    deny net, fs, exec
  }

  contract {
    public op ping() -> { ok: bool } {
      route: "GET /v1/ping"
      status: 200
      errors: none
      post: result.ok
    }

    // A monitoring system cannot hold a Keycloak token, so the webhook carries
    // a per-service token. Only its scrypt record is stored (hash/verify), and
    // the alert is published before anything touches Postgres.
    public op ingestAlert(serviceSlug: string, token: string, rule: string, severity: string = "SEV3", source: string = "", detail: string = "") -> AlertAccepted {
      route: "POST /v1/alerts"
      status: 202
      errors: Invalid, NotFound, Forbidden, Unavailable
      post: result.alertId != null
      on error Invalid: serviceSlug != null
      on error NotFound: serviceSlug != null
      on error Forbidden: serviceSlug != null
      on error Unavailable: serviceSlug != null
    }

    // The token is returned once, here. The ledger keeps only its hash.
    auth op registerService(name: string, slug: string, tier: int, team: string) -> ServiceToken {
      route: "POST /v1/services"
      status: 201
      errors: Unauthorized, Invalid, Conflict
      post: result.service != null
      on error Unauthorized: slug != null
      on error Invalid: slug != null
      on error Conflict: slug != null
    }

    auth op services() -> list<ServiceView> {
      route: "GET /v1/services"
      status: 200
      errors: Unauthorized
      post: result != null
      on error Unauthorized: result != null
    }

    // The human door: open an incident without waiting for a webhook.
    auth op openIncident(serviceId: string, title: string, severity: string = "SEV3") -> Incident {
      route: "POST /v1/incidents"
      status: 201
      errors: Unauthorized, Invalid, NotFound
      post: result.id != null
      on error Unauthorized: serviceId != null
      on error Invalid: title != null
      on error NotFound: serviceId != null
    }

    // The first ack wins: the second one keeps the original ack time and the
    // response says so by returning the row unchanged.
    auth op ack(incidentId: string, note: string = "") -> Incident {
      route: "POST /v1/incidents/:incidentId/ack"
      status: 200
      errors: Unauthorized, Invalid, NotFound, Conflict
      post: result.id != null
      on error Unauthorized: incidentId != null
      on error Invalid: incidentId != null
      on error NotFound: incidentId != null
      on error Conflict: incidentId != null
    }

    auth op resolve(incidentId: string, note: string = "") -> Incident {
      route: "POST /v1/incidents/:incidentId/resolve"
      status: 200
      errors: Unauthorized, Invalid, NotFound, Conflict
      post: result.id != null
      on error Unauthorized: incidentId != null
      on error Invalid: incidentId != null
      on error NotFound: incidentId != null
      on error Conflict: incidentId != null
    }

    // The open desk: what a responder sees first.
    auth op incidents(serviceId: string) -> list<Incident> {
      route: "GET /v1/services/:serviceId/incidents"
      status: 200
      errors: Unauthorized, Invalid, NotFound
      post: result != null
      on error Unauthorized: serviceId != null
      on error Invalid: serviceId != null
      on error NotFound: serviceId != null
    }

    auth op incident(incidentId: string) -> IncidentView {
      route: "GET /v1/incidents/:incidentId"
      status: 200
      errors: Unauthorized, NotFound
      post: result.incident != null
      on error Unauthorized: incidentId != null
      on error NotFound: incidentId != null
    }

    // Evidence is written to S3 and its ledger row is created before the seal
    // is asked for; the seal itself is computed by the Node sealer because
    // neither Go nor Python may import a hash library (#91, #100).
    auth op uploadEvidence(incidentId: string, name: string, body: string) -> Evidence {
      route: "POST /v1/incidents/:incidentId/evidence"
      status: 201
      errors: Unauthorized, Invalid, NotFound, Unavailable
      post: result.id != null
      on error Unauthorized: incidentId != null
      on error Invalid: name != null
      on error NotFound: incidentId != null
      on error Unavailable: incidentId != null
    }

    // The chain is the point: a fresh hash is computed from the object and
    // compared with the stored seal, which itself was chained on the previous
    // seal. Editing any object invalidates every seal after it.
    auth op verifyEvidence(evidenceId: string) -> SealCheck {
      route: "GET /v1/evidence/:evidenceId/seal"
      status: 200
      errors: Unauthorized, Invalid, NotFound, Unavailable
      post: result.ok != null
      on error Unauthorized: evidenceId != null
      on error Invalid: evidenceId != null
      on error NotFound: evidenceId != null
      on error Unavailable: evidenceId != null
    }

    auth op postmortem(incidentId: string) -> Postmortem {
      route: "POST /v1/incidents/:incidentId/postmortem"
      status: 201
      errors: Unauthorized, Invalid, NotFound, Unavailable
      post: result.key != null
      on error Unauthorized: incidentId != null
      on error Invalid: incidentId != null
      on error NotFound: incidentId != null
      on error Unavailable: incidentId != null
    }

    // Cosine over the embedder's vectors: the neighbours are real, not labels.
    auth op similar(incidentId: string) -> list<Similar> {
      route: "GET /v1/incidents/:incidentId/similar"
      status: 200
      errors: Unauthorized, Invalid, NotFound, Unavailable
      post: result != null
      on error Unauthorized: incidentId != null
      on error Invalid: incidentId != null
      on error NotFound: incidentId != null
      on error Unavailable: incidentId != null
    }

    auth op stats(serviceId: string) -> ServiceStats {
      route: "GET /v1/services/:serviceId/stats"
      status: 200
      errors: Unauthorized, Invalid, NotFound
      post: result.serviceId != null
      on error Unauthorized: serviceId != null
      on error Invalid: serviceId != null
      on error NotFound: serviceId != null
    }

    // One clean alert -> one incident row, one ClickHouse row, one websocket
    // event, one escalation timer. A repeat attaches to the open incident.
    job alert(alertId: string, serviceId: string, fingerprint: string, title: string, severity: string, rule: string, source: string, detail: string, count: int) {
      on: events.alerts_clean
      retry: 3
      effects: LedgerApi.openOrAttach, LedgerApi.attachAlert, LedgerApi.addEntry, lake.append,
              live.publish, events.publishLater, uuid.new
      errors: none
    }

    // The timer that makes an unacked incident louder. Level 1 pages the team,
    // level 2 mails the on-call, level 3 stops (the desk is already loud).
    job escalate(incidentId: string, serviceId: string, level: int) {
      on: events.escalate
      retry: 2
      effects: LedgerApi.incident, LedgerApi.service, LedgerApi.addEntry,
              pager.call, post.send, live.publish, events.publishLater
      errors: none
    }

    // The seal: read the object back, hash it, chain it on the previous seal.
    job seal(evidenceId: string, incidentId: string) {
      on: events.evidence_seal
      retry: 3
      effects: LedgerApi.evidence, LedgerApi.listEvidence, LedgerApi.setSeal,
              files.getBytes, live.publish
      errors: none
    }
  }
}

// The system of record. Python is the only SQL writer in the module.
service Ledger : http {
  language: python
  uses store: sql(ttl: 31536000s)
  uses events: queue
  uses uuid: ids

  effects {
    allow store.insert, store.fetch, store.find, store.update, store.updateWhere, store.count,
          uuid.new, events.publish
    deny net, fs, exec
  }

  rules {
    unique ServiceRec.slug
    index Incident.serviceId
    index Incident.fingerprint
    index TimelineEntry.incidentId
    index Evidence.incidentId
  }

  contract {
    public op ping() -> { ok: bool } {
      route: "GET /v1/ping"
      status: 200
      errors: none
      post: result.ok
    }

    public op serviceBySlug(slug: string) -> ServiceRec {
      route: "GET /v1/services/by-slug/:slug"
      status: 200
      errors: NotFound
      post: result.id != null
      on error NotFound: slug != null
    }

    public op registerService(name: string, slug: string, tier: int, team: string, oncallEmail: email, tokenHash: string) -> ServiceView {
      route: "POST /v1/services"
      status: 201
      errors: Invalid, Conflict
      post: result.id != null
      on error Invalid: slug != null
      on error Conflict: slug != null
    }

    public op service(serviceId: string) -> ServiceRec {
      route: "GET /v1/services/:serviceId"
      status: 200
      errors: NotFound
      post: result.id != null
      on error NotFound: serviceId != null
    }

    public op serviceStats(serviceId: string) -> ServiceCounters {
      route: "GET /v1/services/:serviceId/counters"
      status: 200
      errors: none
      post: result.opened != null
    }

    public op listServices() -> list<ServiceView> {
      route: "GET /v1/services"
      status: 200
      errors: none
      post: result != null
    }

    // One open incident per fingerprint. The lookup and the insert are two
    // statements: two alerts of one storm can open two incidents until a
    // transaction spans them (#98). The unique index below is on the slug, not
    // on the fingerprint, because a resolved incident keeps its fingerprint.
    public op openOrAttach(serviceId: string, fingerprint: string, title: string, severity: string, commanderId: string, commanderEmail: email) -> OpenResult {
      route: "POST /v1/incidents"
      status: 201
      errors: Invalid
      post: result.incident != null
      on error Invalid: serviceId != null
    }

    public op incident(incidentId: string) -> Incident {
      route: "GET /v1/incidents/:incidentId"
      status: 200
      errors: NotFound
      post: result.id != null
      on error NotFound: incidentId != null
    }

    // A repeat alert does not open a second incident; it bumps the counter.
    public op attachAlert(incidentId: string) -> Incident {
      route: "POST /v1/incidents/:incidentId/alerts"
      status: 200
      errors: NotFound
      post: result.id != null
      on error NotFound: incidentId != null
    }

    // The first ack wins: the conditional update is the whole mechanism.
    public op ack(incidentId: string, actorId: string, actorEmail: email, mttaSeconds: int) -> Incident {
      route: "POST /v1/incidents/:incidentId/ack"
      status: 200
      errors: NotFound, Conflict
      post: result.id != null
      on error NotFound: incidentId != null
      on error Conflict: incidentId != null
    }

    public op resolve(incidentId: string, actorId: string, actorEmail: email, mttrSeconds: int) -> Incident {
      route: "POST /v1/incidents/:incidentId/resolve"
      status: 200
      errors: NotFound, Conflict
      post: result.id != null
      on error NotFound: incidentId != null
      on error Conflict: incidentId != null
    }

    public op timeline(incidentId: string) -> list<TimelineEntry> {
      route: "GET /v1/incidents/:incidentId/timeline"
      status: 200
      errors: none
      post: result != null
    }

    public op addEntry(incidentId: string, kind: string, actorId: string, actorEmail: email, text: string) -> TimelineEntry {
      route: "POST /v1/incidents/:incidentId/timeline"
      status: 201
      errors: Invalid
      post: result.id != null
      on error Invalid: incidentId != null
    }

    public op addEvidence(incidentId: string, key: string, name: string, size: int) -> Evidence {
      route: "POST /v1/incidents/:incidentId/evidence"
      status: 201
      errors: Invalid
      post: result.id != null
      on error Invalid: incidentId != null
    }

    public op setSeal(evidenceId: string, prev: string, sha256: string, chain: string) -> Evidence {
      route: "POST /v1/evidence/:evidenceId/seal"
      status: 200
      errors: NotFound
      post: result.id != null
      on error NotFound: evidenceId != null
    }

    public op evidence(evidenceId: string) -> Evidence {
      route: "GET /v1/evidence/:evidenceId"
      status: 200
      errors: NotFound
      post: result.id != null
      on error NotFound: evidenceId != null
    }

    public op listEvidence(incidentId: string) -> list<Evidence> {
      route: "GET /v1/incidents/:incidentId/evidence"
      status: 200
      errors: none
      post: result != null
    }

    public op listOpen(serviceId: string) -> list<Incident> {
      route: "GET /v1/services/:serviceId/incidents"
      status: 200
      errors: none
      post: result != null
    }

    // The audit trail is written by a consumer, not by the request: the API
    // publishes and does not wait.
    job audit(incidentId: string, kind: string, actorId: string, text: string) {
      on: events.audit
      retry: 3
      effects: store.insert, store.find, uuid.new
      errors: none
    }
  }
}

// The storm valve. It sees every raw alert and lets one in three through, so
// Postgres sees a decision, not a flood.
service Edge : http {
  language: go
  uses windows: kv
  uses events: queue

  effects {
    allow windows.get, windows.set, events.publish
    deny net, fs, exec
  }

  contract {
    public op ping() -> { ok: bool } {
      route: "GET /v1/ping"
      status: 200
      errors: none
      post: result.ok
    }

    job dedup(alertId: string, serviceId: string, fingerprint: string, title: string, severity: string, rule: string, source: string, detail: string) {
      on: events.alerts_raw
      retry: 3
      effects: windows.get, windows.set, events.publish
      errors: none
    }
  }
}

environment dev {
  bind store -> postgres(host: "db", port: 5432)
  bind limits -> redis(host: "queue", port: 6379)
  bind windows -> redis(host: "queue", port: 6379)
  bind events -> redis(host: "queue", port: 6379)
  bind files -> s3(host: "s3", port: 9000)
  bind live -> websocket()
  bind lake -> clickhouse
  bind assistant -> openai(baseUrl: "http://host.docker.internal:9099/v1", model: "arcod-mock", dim: 8)
  bind pager -> endpoint(url: "http://host.docker.internal:9098")
  bind post -> mailpit
  bind auth -> keycloak(host: "idp", import: "realm.json")
  bind signer -> local
  bind uuid -> local
  bind LedgerApi -> endpoint(url: "http://service-ledger:3000")
  deploy docker
}

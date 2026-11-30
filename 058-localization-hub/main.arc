module localization_hub @0.1.0 {
  meta {
    owner: "@genry"
    status: "draft"
    since: "2026-11-30"
  }
}

use capability arcod.std.sql @1
use capability arcod.std.queue @1
use capability arcod.std.blob @1
use capability arcod.std.mail @1
use capability arcod.std.identity @1
use capability arcod.std.ids @1

// A localization hub: a product owner imports source strings, translators
// submit target-language text, a Python quality service scores each submission
// against placeholders and the project glossary, the owner approves the good
// ones, and a consumer publishes a downloadable JSON bundle to S3.
//
// The import split runs in Go (it only needs the queue and a kv marker), the
// edge and the bundle builder are Node, and the quality gate is Python.

type Project = {
  id: string,
  ownerId: string,
  name: string,
  ownerEmail: string,
  sourceLocale: string,
  targetLocale: string,
  // Glossary pairs "source=target", for example "cart=Warenkorb".
  glossary: list<string>,
  status: string,
  createdAt: datetime
}

type Member = {
  id: string,
  projectId: string,
  userId: string,
  role: string,
  createdAt: datetime
}

type ImportJob = {
  id: string,
  projectId: string,
  s3Key: string,
  status: string,
  rows: int,
  words: int,
  createdAt: datetime,
  completedAt: datetime?
}

// status: new | auto_ok | needs_review | approved | rejected.
// score and issues come from the Python quality service on submit, never from
// the edge, so every language sees the same gate.
type Translation = {
  id: string,
  projectId: string,
  msgKey: string,
  sourceText: string,
  translatedText: string,
  words: int,
  score: int,
  issues: list<string>,
  status: string,
  updatedAt: datetime,
  createdAt: datetime
}

type Bundle = {
  id: string,
  projectId: string,
  version: int,
  s3Key: string,
  status: string,
  createdAt: datetime,
  publishedAt: datetime?
}

type Quality = {
  score: int,
  issues: list<string>,
  suggestion: string
}

type Stats = {
  total: int,
  approved: int,
  needsReview: int,
  pending: int,
  words: int,
  bundles: int
}

error Unauthorized
error Invalid
error NotFound
error Forbidden
error Conflict

// The Python quality gate. It sees the source text, the submitted translation
// and the glossary pairs, and answers a score plus every rule that failed.
external service QualityApi : http {
  contract {
    op analyze(sourceText: string, translatedText: string, glossary: string, locale: string) -> Quality {
      route: "POST /v1/analyze"
    }
  }
}

// The edge and the two Node consumers. It owns Postgres, the Redis queue, the
// import and bundle objects in S3, Mailpit and Keycloak.
service Api : http {
  uses store: sql(ttl: 31536000s)
  uses events: queue
  uses files: blob
  uses mail: mail
  uses auth: identity
  uses uuid: ids

  effects {
    allow store.insert, store.fetch, store.find, store.update, store.updateWhere,
          store.count, store.aggregate,
          events.publish, events.dead,
          files.putBytes, files.getBytes,
          mail.send, auth.actor, uuid.new,
          QualityApi.analyze
    deny net, fs, exec
  }

  rules {
    unique Member.(projectId, userId)
    unique Translation.(projectId, msgKey)
    unique Bundle.(projectId, version)
  }

  contract {
    // Any authenticated user can open a project; the owner is the only one who
    // imports, approves and publishes. The glossary is a list of
    // "source=target" pairs, checked per message.
    auth op createProject(name: string, ownerEmail: string, sourceLocale: string, targetLocale: string, glossary: list<string>) -> Project {
      route: "POST /v1/projects"
      effects: store.insert, auth.actor, uuid.new
      errors: Unauthorized, Invalid
      post: result.id != null
      on error Unauthorized: name != null
      on error Invalid: name != null
    }

    // Owned projects plus the ones joined as a translator.
    auth op myProjects() -> list<Project> {
      route: "GET /v1/projects"
      effects: store.find, store.fetch, auth.actor
      errors: Unauthorized
      post: result != null
      on error Unauthorized: result != null
    }

    // A translator joins a project with its id; the second join answers 200
    // with the same membership instead of a duplicate row.
    auth op joinProject(projectId: string) -> Member {
      route: "POST /v1/projects/:projectId/join"
      status: created 201, existed 200
      effects: store.fetch, store.find, store.insert, auth.actor, uuid.new
      errors: Unauthorized, NotFound
      post: result.id != null
      on error Unauthorized: projectId != null
      on error NotFound: projectId != null
    }

    // Import is owner-only. The raw CSV is kept in S3 for audit, and the same
    // text goes to the Go splitter through the queue.
    auth op importCsv(projectId: string, key: string, csv: string) -> ImportJob {
      route: "POST /v1/projects/:projectId/imports"
      effects: store.fetch, store.find, store.insert, files.putBytes,
              events.publish, auth.actor, uuid.new
      errors: Unauthorized, Invalid, NotFound, Forbidden
      post: result.id != null
      on error Unauthorized: projectId != null
      on error Invalid: csv != null
      on error NotFound: projectId != null
      on error Forbidden: projectId != null
    }

    auth op imports(projectId: string) -> list<ImportJob> {
      route: "GET /v1/projects/:projectId/imports"
      effects: store.fetch, store.find, auth.actor
      errors: Unauthorized, NotFound, Forbidden
      post: result != null
      on error Unauthorized: projectId != null
      on error NotFound: projectId != null
      on error Forbidden: projectId != null
    }

    // Owner and joined translators see the catalogue.
    auth op messages(projectId: string) -> list<Translation> {
      route: "GET /v1/projects/:projectId/messages"
      effects: store.fetch, store.find, auth.actor
      errors: Unauthorized, NotFound, Forbidden
      post: result != null
      on error Unauthorized: projectId != null
      on error NotFound: projectId != null
      on error Forbidden: projectId != null
    }

    // A translator submits text; the Python service decides whether it passes
    // the quality gate (score >= 80) or needs a human review.
    auth op submit(projectId: string, msgKey: string, text: string) -> Translation {
      route: "POST /v1/projects/:projectId/messages/:msgKey/translation"
      effects: store.fetch, store.find, store.update, auth.actor,
              QualityApi.analyze
      errors: Unauthorized, Invalid, NotFound, Forbidden
      post: result.id != null
      on error Unauthorized: projectId != null
      on error Invalid: text != null
      on error NotFound: projectId != null
      on error Forbidden: projectId != null
    }

    // Approval is the owner's gate: only an auto_ok message can be approved,
    // a needs_review one must be resubmitted with the issues fixed.
    auth op approve(projectId: string, msgKey: string) -> Translation {
      route: "POST /v1/projects/:projectId/messages/:msgKey/approve"
      status: 200
      effects: store.fetch, store.find, store.update, auth.actor
      errors: Unauthorized, NotFound, Forbidden, Conflict
      post: result.id != null
      on error Unauthorized: projectId != null
      on error NotFound: projectId != null
      on error Forbidden: projectId != null
      on error Conflict: projectId != null
    }

    auth op reject(projectId: string, msgKey: string, reason: string) -> Translation {
      route: "POST /v1/projects/:projectId/messages/:msgKey/reject"
      status: 200
      effects: store.fetch, store.find, store.update, auth.actor
      errors: Unauthorized, Invalid, NotFound, Forbidden, Conflict
      post: result.id != null
      on error Unauthorized: projectId != null
      on error Invalid: reason != null
      on error NotFound: projectId != null
      on error Forbidden: projectId != null
      on error Conflict: reason != null
    }

    // Publishing freezes the approved strings into a new numbered bundle.
    // The heavy work (S3 bytes and mail) is the buildBundle consumer.
    auth op publish(projectId: string) -> Bundle {
      route: "POST /v1/projects/:projectId/publish"
      effects: store.fetch, store.find, store.count, store.insert,
              events.publish, auth.actor, uuid.new
      errors: Unauthorized, NotFound, Forbidden, Conflict
      post: result.id != null
      on error Unauthorized: projectId != null
      on error NotFound: projectId != null
      on error Forbidden: projectId != null
      on error Conflict: projectId != null
    }

    // A published bundle is public: clients download the exact JSON bytes.
    public op bundle(projectId: string, version: string) -> bytes {
      route: "GET /v1/projects/:projectId/bundles/:version"
      file: "application/json", "bundle.json"
      effects: store.find, files.getBytes
      errors: Invalid, NotFound
      post: result != null
      on error Invalid: version != null
      on error NotFound: projectId != null
    }

    auth op stats(projectId: string) -> Stats {
      route: "GET /v1/projects/:projectId/stats"
      effects: store.fetch, store.find, store.count, store.aggregate, auth.actor
      errors: Unauthorized, NotFound, Forbidden
      post: result != null
      on error Unauthorized: projectId != null
      on error NotFound: projectId != null
      on error Forbidden: projectId != null
    }

    public op dead() -> list<string> {
      route: "GET /v1/dead"
      effects: events.dead
      errors: none
      post: result != null
    }

    // Consumer 1: write the split rows the Go service published. A replay of
    // the same import inserts nothing because (projectId, msgKey) is unique
    // and the body checks before inserting.
    job ingest(importId: string, projectId: string, locale: string, payload: string) {
      on: events.segmented
      retry: 3
      effects: store.fetch, store.find, store.insert, store.update, uuid.new
      errors: none
    }

    // Consumer 2: collect approved rows, write the JSON bundle to S3, mark the
    // bundle published and mail the owner a pointer. A redelivery of a
    // published bundle is a no-op.
    job buildBundle(bundleId: string) {
      on: events.bundles
      retry: 3
      effects: store.fetch, store.find, store.update, files.putBytes, mail.send
      errors: none
    }
  }
}

// Go import splitter. It owns no SQL and no S3: the Node edge passes the CSV
// text, Go splits and counts words, stores a one-shot marker and publishes the
// segmented rows back. This is also the multilingual check for the Go kit.
service Segmenter : http {
  language: go
  uses calcs: kv
  uses events: queue

  effects {
    allow calcs.get, calcs.set, calcs.has, events.publish
  }

  contract {
    public op ping() -> { ok: bool } {
      route: "GET /v1/segmenter/ping"
      post: result.ok
    }

    job segment(importId: string, projectId: string, locale: string, csv: string) {
      on: events.imports
      retry: 3
    }
  }
}

// Python quality service. Stdlib only: placeholders and glossary pairs are
// checked here so the Node edge never re-implements the rule table.
service Quality : http {
  language: python

  contract {
    public op analyze(sourceText: string, translatedText: string, glossary: string, locale: string) -> Quality {
      route: "POST /v1/analyze"
      status: 200
      post: result.score >= 0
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
  bind calcs -> redis(host: "queue", port: 6379)
  bind QualityApi -> endpoint(url: "http://service-quality:3000")
  deploy docker
}

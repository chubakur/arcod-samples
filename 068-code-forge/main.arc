module code_forge @0.1.0 {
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
use capability arcod.std.mail @1
use capability arcod.std.identity @1
use capability arcod.std.ids @1

// CodeForge: a small code-hosting platform with a review gate.
//
//   Api (Node)      the only public door and the only SQL writer: repositories,
//                   commits (file contents in the object store), pull requests,
//                   merge, the review letter and the CI webhook.
//   Packer (Go)     the diff engine: it reads the two commit manifests and the
//                   changed files from the object store, builds a line diff,
//                   scans the added lines for secrets and smells, writes the
//                   patch object and publishes the numbers.
//   Reviewer (Python) the review policy: it consumes the diff report, scores it,
//                   decides pass/warn/blocked, keeps its counters and publishes
//                   the verdict that the Node finisher applies.
//
// Three runtimes, six external systems (Postgres, Redis, S3, Keycloak, Mailpit,
// CI hook) and four consumers: the Go diff, the Python review, the Node
// finisher and the Node webhook delivery.

type Repo = {
  id: string,
  ownerId: string,
  ownerEmail: email,
  name: string,
  slug: string,
  createdAt: datetime
}

type FileEntry = {
  path: string,
  content: string
}

type Branch = {
  id: string,
  repoId: string,
  name: string,
  headCommitId: string,
  updatedAt: datetime
}

type Commit = {
  id: string,
  repoId: string,
  branch: string,
  parentId: string,
  message: string,
  author: string,
  files: int,
  lines: int,
  createdAt: datetime
}

type PullRequest = {
  id: string,
  repoId: string,
  number: int,
  title: string,
  sourceBranch: string,
  targetBranch: string,
  baseCommitId: string,
  headCommitId: string,
  author: string,
  authorEmail: email,
  phase: string,
  verdict: string,
  riskScore: int,
  notes: string,
  additions: int,
  deletions: int,
  filesChanged: int,
  patchKey: string,
  createdAt: datetime,
  updatedAt: datetime
}

type RepoStats = {
  repoId: string,
  commits: int,
  pulls: int,
  open: int,
  merged: int,
  blocked: int,
  additions: int
}

// The CI provider. It receives one event per merge and answers with a receipt;
// a 5xx is retried by the queue job.
external service CiHook : http {
  contract {
    op notify(event: string, prId: string, repoId: string) -> { ok: bool } {
      route: "POST /hooks/forge"
    }
  }
}

error Unauthorized
error Invalid
error NotFound
error Forbidden
error Conflict
error Unavailable

// The public API and the single writer of the schema.
service Api : http {
  uses store: sql(ttl: 31536000s)
  uses events: queue
  uses files: blob
  uses mail: mail
  uses auth: identity
  uses uuid: ids

  effects {
    allow store.insert, store.fetch, store.find, store.update, store.count,
          events.publish,
          files.put, files.get, files.putBytes, files.getBytes,
          mail.send, auth.actor, uuid.new,
          CiHook.notify
    deny net, fs, exec
  }

  rules {
    unique Repo.slug
    unique Branch.(repoId, name)
    index Commit.repoId
    index Branch.repoId
    index PullRequest.repoId
  }

  contract {
    public op ping() -> { ok: bool } {
      route: "GET /v1/ping"
      status: 200
      errors: none
      post: result.ok
    }

    // The owner is the verified caller: subject and address both come from the
    // token. Unavailable means the token carried no address, so the review
    // letter would have no recipient.
    auth op createRepo(name: string, slug: string) -> Repo {
      route: "POST /v1/repos"
      status: 201
      errors: Unauthorized, Invalid, Conflict, Unavailable
      post: result.id != null
      on error Unauthorized: slug != null
      on error Invalid: slug != null
      on error Conflict: slug != null
      on error Unavailable: slug != null
    }

    // One commit carries the files it writes; the body is the new content of
    // each path. The manifest and every file land in the object store, and the
    // branch head moves to the new commit.
    auth op push(repoId: string, branch: string, message: string, files: list<FileEntry>) -> Commit {
      route: "POST /v1/repos/:repoId/commits"
      status: 201
      errors: Unauthorized, Invalid, NotFound, Forbidden
      post: result.id != null
      on error Unauthorized: repoId != null
      on error Invalid: branch != null
      on error NotFound: repoId != null
      on error Forbidden: repoId != null
    }

    auth op openPull(repoId: string, title: string, sourceBranch: string, targetBranch: string) -> PullRequest {
      route: "POST /v1/repos/:repoId/pulls"
      status: 202
      errors: Unauthorized, Invalid, NotFound, Forbidden, Conflict
      post: result.id != null
      on error Unauthorized: repoId != null
      on error Invalid: sourceBranch != null
      on error NotFound: repoId != null
      on error Forbidden: repoId != null
      on error Conflict: sourceBranch != null
    }

    auth op showPull(pullId: string) -> PullRequest {
      route: "GET /v1/pulls/:pullId"
      status: 200
      errors: Unauthorized, NotFound
      post: result.id != null
      on error Unauthorized: pullId != null
      on error NotFound: pullId != null
    }

    auth op pulls(repoId: string) -> list<PullRequest> {
      route: "GET /v1/repos/:repoId/pulls"
      status: 200
      errors: Unauthorized, NotFound, Forbidden
      post: result != null
      on error Unauthorized: repoId != null
      on error NotFound: repoId != null
      on error Forbidden: repoId != null
    }

    // Fast-forward only: the target branch moves to the reviewed head. A
    // blocked review cannot merge, and a re-delivered merge answers Conflict.
    auth op mergePull(pullId: string) -> PullRequest {
      route: "POST /v1/pulls/:pullId/merge"
      status: 200
      errors: Unauthorized, NotFound, Forbidden, Conflict
      post: result.phase != null
      on error Unauthorized: pullId != null
      on error NotFound: pullId != null
      on error Forbidden: pullId != null
      on error Conflict: pullId != null
    }

    // The patch object the Go diff engine wrote, served byte for byte.
    auth op patchFile(pullId: string) -> bytes {
      route: "GET /v1/pulls/:pullId/patch"
      status: 200
      errors: Unauthorized, NotFound, Forbidden, Unavailable
      file: "text/x-diff", "changes.diff"
      post: result != null
      on error Unauthorized: pullId != null
      on error NotFound: pullId != null
      on error Forbidden: pullId != null
      on error Unavailable: pullId != null
    }

    auth op stats(repoId: string) -> RepoStats {
      route: "GET /v1/repos/:repoId/stats"
      status: 200
      errors: Unauthorized, NotFound, Forbidden
      post: result.repoId != null
      on error Unauthorized: repoId != null
      on error NotFound: repoId != null
      on error Forbidden: repoId != null
    }

    // The Python verdict becomes the durable phase, the numbers and a letter.
    // A re-delivered message sees a pull that already left "diffing".
    job finalize(prId: string, verdict: string, score: int, notes: string, additions: int, deletions: int, filesChanged: int, patchKey: string) {
      on: events.pr_reviewed
      retry: 3
      effects: store.fetch, store.update, store.updateWhere, mail.send
      errors: none
    }

    // One event per merge to the CI provider; a 5xx throws and the queue
    // retries the same pull, because the provider is idempotent by pull id.
    job deliver(prId: string, repoId: string, event: string) {
      on: events.pr_merged
      retry: 4
      effects: CiHook.notify
      errors: none
    }
  }
}

// The diff engine. It has no HTTP contract beyond a probe and no SQL at all:
// its inputs are object keys and its output is an object key plus a message.
service Packer : http {
  language: go
  uses files: blob
  uses events: queue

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

    job diff(prId: string, repoId: string, title: string, author: string, baseCommitId: string, headCommitId: string, baseManifestKey: string, headManifestKey: string) {
      on: events.pr_diff
      retry: 2
      effects: files.get, files.put, events.publish
      errors: none
    }
  }
}

// The review policy. It owns no table: the numbers arrive in the message and
// the counters live in the shared key-value store, so the schema keeps exactly
// one writer (the Node API).
service Reviewer : http {
  language: python
  uses counters: kv
  uses events: queue

  effects {
    allow counters.get, counters.set, counters.counter, events.publish
  }

  contract {
    public op ping() -> { ok: bool } {
      route: "GET /v1/ping"
      status: 200
      errors: none
      post: result.ok
    }

    job review(prId: string, title: string, author: string, additions: int, deletions: int, filesChanged: int, findings: string, patchKey: string) {
      on: events.pr_diffed
      retry: 3
      effects: counters.get, counters.set, counters.counter, events.publish
      errors: none
    }
  }
}

environment dev {
  bind store -> postgres(host: "db", port: 5432)
  bind counters -> redis(host: "queue", port: 6379)
  bind events -> redis(host: "queue", port: 6379)
  bind files -> s3(host: "s3", port: 9000)
  bind mail -> mailpit
  bind auth -> keycloak(host: "idp", import: "realm.json")
  bind uuid -> local
  bind CiHook -> endpoint(url: "http://host.docker.internal:8095")
  deploy docker
}

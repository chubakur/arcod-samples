module identity_vault @0.1.0 {
  meta {
    owner: "@genry"
    status: draft
    since: "2026-12-03"
  }
}

use capability arcod.std.sql @1
use capability arcod.std.kv @1
use capability arcod.std.queue @1
use capability arcod.std.mail @1
use capability arcod.std.hash @1
use capability arcod.std.ids @1

// IdentityVault: accounts, passwords, reset mail and sessions for one product.
//
//   Api (Node)      the public door: registration, login, logout, reset mail,
//                   the session list and the counters. It owns Postgres and
//                   writes every row; it hashes passwords (scrypt) and reset
//                   tokens (sha256) with the hash capability.
//   Issuer (Go)     a tiny signing service: it turns a user id and a TTL into
//                   an HMAC token and verifies one. It stores nothing, so a
//                   token is valid until it expires; revocation lives in the
//                   Session row the Api owns.
//   Risk (Python)   a consumer on login_attempt: velocity counters in Redis,
//                   a leak-check over HTTP, a hash chain of every verdict and
//                   a risk_scored message the Api consumes to flag the user.
//
// Five providers (postgres, redis, mailpit, local, endpoint), four external
// systems (Postgres, Redis, Mailpit, the Go issuer) plus the leak mock.

type User = {
  id: string,
  email: email,
  name: string,
  passwordHash: string,
  riskScore: int,
  status: string,
  createdAt: string,
  lastLoginAt: string
}

type UserView = {
  id: string,
  email: email,
  name: string,
  riskScore: int,
  status: string,
  createdAt: string,
  lastLoginAt: string
}

type Session = {
  id: string,
  userId: string,
  tokenId: string,
  expiresAt: int,
  ip: string,
  userAgent: string,
  risk: int,
  createdAt: string
}

type SessionView = {
  id: string,
  userId: string,
  tokenId: string,
  expiresAt: int,
  ip: string,
  risk: int,
  createdAt: string
}

type LoginEvent = {
  id: string,
  userId: string,
  outcome: string,
  ip: string,
  risk: int,
  at: string
}

type Reset = {
  id: string,
  userId: string,
  tokenHash: string,
  expiresAt: int,
  usedAt: string
}

type LoginReply = {
  user: UserView,
  token: string,
  expiresAt: int,
  sessionId: string,
  risk: int,
  status: string
}

type ResetRequested = {
  sent: bool,
  expiresAt: int
}

type ResetDone = {
  ok: bool,
  sessionsRevoked: int
}

type VaultStats = {
  users: int,
  sessions: int,
  logins: int,
  failures: int,
  highRisk: int
}

error Invalid
error Unauthorized
error Conflict
error NotFound
error Unavailable

external service Issuer : http {
  contract {
    op issue(userId: string, ttlSeconds: int) -> { token: string, expiresAt: int } {
      route: "POST /v1/issue"
    }
    op verify(token: string) -> { valid: bool, userId: string, expiresAt: int } {
      route: "POST /v1/verify"
    }
  }
}

external service LeakApi : http {
  contract {
    op check(email: string) -> { breaches: int } {
      route: "GET /v1/check/:email"
    }
  }
}

service Api : http {
  language: node
  uses store: sql
  uses events: queue
  uses mail: mail
  uses signer: hash
  uses uuid: ids

  effects {
    allow store.insert, store.fetch, store.find, store.update, store.remove, store.count,
          events.publish,
          mail.send,
          signer.hash, signer.verify, signer.digest,
          uuid.new,
          Issuer.issue
  }

  rules {
    unique User.email
    unique Reset.tokenHash
    index Session.userId
    index LoginEvent.userId
  }

  contract {
    public op ping() -> { ok: bool } {
      route: "GET /v1/ping"
      status: 200
      errors: none
      post: result.ok
    }

    public op register(email: email, password: string, name: string) -> UserView {
      route: "POST /v1/register"
      status: 201
      effects: store.insert, store.find, mail.send, events.publish, signer.hash, uuid.new
      errors: Invalid, Conflict
      post: result.id != null
      on error Invalid: email != null
      on error Conflict: email != null
    }

    public op login(email: email, password: string, ip: string, userAgent: string) -> LoginReply {
      route: "POST /v1/login"
      status: 200
      effects: store.find, store.insert, store.update, events.publish,
               signer.verify, uuid.new, Issuer.issue
      errors: Invalid, Unauthorized, Unavailable
      post: result.token != null
      on error Invalid: email != null
      on error Unauthorized: email != null
      on error Unavailable: email != null
    }

    public op logout(sessionId: string) -> { revoked: bool } {
      route: "POST /v1/logout"
      status: 200
      effects: store.remove
      errors: none
      post: result != null
    }

    public op sessions(userId: string) -> list<SessionView> {
      route: "GET /v1/users/:userId/sessions"
      status: 200
      effects: store.find
      errors: none
      post: result != null
    }

    public op requestReset(email: email) -> ResetRequested {
      route: "POST /v1/password/request"
      status: 200
      effects: store.find, store.insert, mail.send, signer.digest, uuid.new
      errors: Invalid
      post: result != null
      on error Invalid: email != null
    }

    public op confirmReset(token: string, newPassword: string) -> ResetDone {
      route: "POST /v1/password/confirm"
      status: 200
      effects: store.fetch, store.update, store.find, store.remove, mail.send, signer.hash, signer.digest
      errors: Invalid, Conflict, NotFound
      post: result.ok
      on error Invalid: token != null
      on error Conflict: token != null
      on error NotFound: token != null
    }

    public op stats() -> VaultStats {
      route: "GET /v1/stats"
      status: 200
      effects: store.count
      errors: none
      post: result != null
    }

    job welcome(email: email, name: string) {
      on: events.welcome
      retry: 2
      effects: mail.send
      errors: none
    }

    job applyRisk(userId: string, score: int, email: email, at: string) {
      on: events.risk_scored
      retry: 2
      effects: store.fetch, store.update, mail.send
      errors: none
    }
  }
}

service IssuerService : http {
  language: go
  uses signer: hash

  effects {
    allow signer.hmac
  }

  contract {
    public op ping() -> { ok: bool } {
      route: "GET /v1/ping"
      status: 200
      errors: none
    }

    public op issue(userId: string, ttlSeconds: int) -> { token: string, expiresAt: int } {
      route: "POST /v1/issue"
      status: 200
      effects: signer.hmac
      errors: none
    }

    public op verify(token: string) -> { valid: bool, userId: string, expiresAt: int } {
      route: "POST /v1/verify"
      status: 200
      effects: signer.hmac
      errors: none
    }
  }
}

service RiskService : http {
  language: python
  uses cache: kv
  uses events: queue
  uses signer: hash

  effects {
    allow cache.get, cache.set, cache.counter,
          events.publish,
          signer.digest,
          LeakApi.check
  }

  contract {
    public op ping() -> { ok: bool } {
      route: "GET /v1/ping"
      status: 200
      errors: none
    }

    job score(userId: string, sessionId: string, email: email, ip: string, outcome: string, at: string) {
      on: events.login_attempt
      retry: 3
      effects: cache.get, cache.set, cache.counter, events.publish, signer.digest, LeakApi.check
      errors: none
    }
  }
}

environment dev {
  bind store -> postgres(host: "db", port: 5432)
  bind cache -> redis(host: "queue", port: 6379)
  bind events -> redis(host: "queue", port: 6379)
  bind mail -> mailpit
  bind signer -> local
  bind uuid -> local
  bind Issuer -> endpoint(url: "http://service-issuer-service:3000")
  bind LeakApi -> endpoint(url: "http://host.docker.internal:9095")
  deploy docker
}

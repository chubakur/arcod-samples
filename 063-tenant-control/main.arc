module tenant_control @0.1.0 {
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

// A multi-tenant SaaS control plane. Keycloak decides who the caller is, the
// Node edge owns the Postgres rows and the invitation letters, a Go meter
// turns each usage event into a Redis counter and a quota warning, and a
// Python auditor counts the actions an admin asks about. Members' export is a
// CSV built from Postgres and written to S3.
//
// Three runtimes, three queue topics, five providers:
//   Node edge -> Postgres + Redis (queue, counters) + S3 + Keycloak + Mailpit
//   Go meter  -> Redis counters, publishes quota warnings
//   Python    -> per-tenant audit counters, one HTTP total

type Tenant = {
  id: string,
  slug: string,
  name: string,
  ownerId: string,
  ownerEmail: email,
  plan: string,
  seatLimit: int,
  region: string,
  status: string,
  createdAt: datetime
}

type Member = {
  id: string,
  tenantId: string,
  userId: string,
  email: email,
  role: string,
  status: string,
  joinedAt: datetime
}

type Invite = {
  id: string,
  tenantId: string,
  email: email,
  role: string,
  token: string,
  phase: string,
  expiresAt: datetime,
  createdAt: datetime
}

type UsageEvent = {
  id: string,
  tenantId: string,
  metric: string,
  quantity: int,
  period: string,
  phase: string,
  createdAt: datetime
}

type TenantUsage = {
  tenantId: string,
  apiCalls: int,
  storageGb: int,
  seatUsed: int,
  seatLimit: int,
  over: bool
}

type AuditTotals = {
  tenantId: string,
  invites: int,
  accepted: int,
  usageEvents: int
}

error Unauthorized
error Invalid
error NotFound
error Forbidden
error Conflict
error Unavailable

external service MeterApi : http {
  contract {
    op usageOf(tenantId: string) -> { apiCalls: int, storageGb: int } {
      route: "GET /v1/meter/:tenantId"
    }
  }
}

external service AuditApi : http {
  contract {
    op totals(tenantId: string) -> AuditTotals {
      route: "GET /v1/audit/:tenantId"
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
  uses quota: kv

  roles: admin

  effects {
    allow store.insert, store.fetch, store.find, store.update, store.count,
          events.publish,
          files.putBytes, files.getBytes,
          mail.send, auth.actor, uuid.new,
          quota.get, quota.set,
          MeterApi.usageOf,
          AuditApi.totals
    deny net, fs, exec
  }

  rules {
    unique Tenant.slug
    unique Invite.token
  }

  contract {
    auth op createTenant(name: string, slug: string, plan: string, seatLimit: int, ownerEmail: email, region: string = "eu") -> Tenant {
      route: "POST /v1/tenants"
      status: 201
      errors: Invalid, Conflict
      post: result.slug != null
      on error Invalid: name != null
      on error Conflict: slug != null
    }

    auth op myTenants() -> list<Tenant> {
      route: "GET /v1/tenants"
      status: 200
      errors: none
      post: result != null
    }

    auth op tenant(tenantId: string) -> Tenant {
      route: "GET /v1/tenants/:tenantId"
      status: 200
      errors: NotFound, Forbidden
      post: result.id != null
      on error NotFound: tenantId != null
      on error Forbidden: tenantId != null
    }

    auth op invite(tenantId: string, email: email, role: string) -> Invite {
      route: "POST /v1/tenants/:tenantId/invites"
      status: 201
      errors: Invalid, NotFound, Forbidden, Conflict
      post: result.token != null
      on error Invalid: email != null
      on error NotFound: tenantId != null
      on error Forbidden: tenantId != null
      on error Conflict: tenantId != null
    }

    auth op acceptInvite(token: string) -> Member {
      route: "POST /v1/invites/:token/accept"
      status: 201
      errors: NotFound, Conflict
      post: result.tenantId != null
      on error NotFound: token != null
      on error Conflict: token != null
    }

    auth op recordUsage(tenantId: string, metric: string, quantity: int) -> UsageEvent {
      route: "POST /v1/tenants/:tenantId/usage"
      status: 201
      errors: Invalid, NotFound, Forbidden
      post: result.metric != null
      on error Invalid: metric != null
      on error NotFound: tenantId != null
      on error Forbidden: tenantId != null
    }

    auth op tenantUsage(tenantId: string) -> TenantUsage {
      route: "GET /v1/tenants/:tenantId/usage"
      status: 200
      errors: NotFound, Forbidden
      post: result.tenantId != null
      on error NotFound: tenantId != null
      on error Forbidden: tenantId != null
    }

    // The CSV is both stored in S3 and answered as bytes with text/csv, so a
    // browser download and an archive copy are the same rows.
    auth op exportMembers(tenantId: string) -> bytes {
      route: "POST /v1/tenants/:tenantId/export"
      status: 201
      errors: NotFound, Forbidden
      file: "text/csv", "members.csv"
      post: result != null
      on error NotFound: tenantId != null
      on error Forbidden: tenantId != null
    }

    auth op tenantAudit(tenantId: string) -> AuditTotals {
      route: "GET /v1/tenants/:tenantId/audit"
      status: 200
      errors: NotFound, Forbidden, Unavailable
      roles: admin
      post: result.tenantId != null
      on error NotFound: tenantId != null
      on error Forbidden: tenantId != null
      on error Unavailable: tenantId != null
    }

    // A quota warning is a background letter, not a request: the meter
    // publishes it once per metric and this consumer mails the owner.
    job quotaWarning(tenantId: string, metric: string, used: int, limit: int) {
      on: events.quota
      retry: 3
      effects: store.fetch, mail.send
      errors: none
    }
  }
}

// Go meter: every usage event increments one Redis counter and compares it to
// the tenant limit the edge wrote at creation. Over the limit it publishes one
// warning per metric (a TTL marker keeps a busy tenant from flooding mail).
service Meter : http {
  language: go
  uses counters: kv
  uses events: queue

  effects {
    allow counters.get, counters.set, events.publish
  }

  contract {
    public op usageOf(tenantId: string) -> { apiCalls: int, storageGb: int } {
      route: "GET /v1/meter/:tenantId"
      status: 200
      errors: none
      post: result.apiCalls >= 0
    }

    job meter(tenantId: string, metric: string, quantity: int, limit: int, period: string) {
      on: events.usage
      retry: 2
      effects: counters.get, counters.set, events.publish
      errors: none
    }
  }
}

// Python auditor: the edge never scans SQL for counters. Each action bumps one
// key, and the admin total is a single endpoint read.
service Audit : http {
  language: python
  uses counters: kv
  uses events: queue

  effects {
    allow counters.get, counters.set
  }

  contract {
    public op totals(tenantId: string) -> AuditTotals {
      route: "GET /v1/audit/:tenantId"
      status: 200
      errors: none
      post: result.tenantId != null
    }

    job audit(tenantId: string, action: string) {
      on: events.audit
      retry: 2
      effects: counters.get, counters.set
      errors: none
    }
  }
}

environment dev {
  bind store -> postgres(host: "db", port: 5432)
  bind events -> redis(host: "queue", port: 6379)
  bind quota -> redis(host: "queue", port: 6379)
  bind counters -> redis(host: "queue", port: 6379)
  bind files -> s3(host: "s3", port: 9000)
  bind mail -> mailpit
  bind auth -> keycloak(host: "idp", import: "realm.json")
  bind uuid -> local
  bind MeterApi -> endpoint(url: "http://service-meter:3000")
  bind AuditApi -> endpoint(url: "http://service-audit:3000")
  deploy docker
}

module api_gateway @0.1.0 {
  meta {
    owner: "@genry"
    status: "draft"
    since: "2026-12-15"
  }
}

use capability arcod.std.endpoint @1
use capability arcod.std.kv @1
use capability arcod.std.queue @1
use capability arcod.std.identity @1
use capability arcod.std.ids @1

type IssuedKey = {
  key: string,
  tenant: string,
  quotaPerMinute: int,
  active: bool,
  createdAt: datetime
}

type Receipt = { status: int, body: string }

type AccessLog = {
  id: string,
  tenant: string,
  apiKey: string,
  method: string,
  path: string,
  status: int,
  size: int,
  at: datetime
}

error Invalid
error NotFound
error Unauthorized status 401
error TooManyRequests status 429
error Unavailable status 503

service Gateway : http {
  uses auth: identity
  uses store: kv
  uses events: queue
  uses upstream: endpoint
  uses uuid: ids

  effects {
    allow store.get, store.set, store.counter, uuid.new,
          events.publish,
          auth.actor, upstream.call
    deny net, fs, exec
  }

  contract {
    public op ping() -> { ok: bool } {
      route: "GET /v1/ping"
      effects: none
      errors: none
      post: result.ok == true
    }

    auth op createKey(tenant: string, quotaPerMinute: int) -> IssuedKey {
      route: "POST /v1/keys"
      status: 201
      effects: store.set, uuid.new
      errors: Invalid
      post: result != null
      on error Invalid: tenant != null
    }

    auth op revokeKey(key: string) -> bool {
      route: "DELETE /v1/keys/:key"
      status: 200
      effects: store.get, store.set
      errors: Invalid, NotFound
      post: result != null
      on error NotFound: key != null
    }

    public op forward(apiKey: string?, payload: string?) -> Receipt {
      route: "ANY /gateway/*"
      effects: store.get, store.counter, events.publish, upstream.call, uuid.new
      errors: Unauthorized, TooManyRequests, Unavailable
      relay: status
    }

  }

  examples {
    example ping_ok {
      when { let answer = ping() }
      then { answer.ok == true }
    }

    example missing_key {
      when { let answer = forward(null, "hello") }
      then { answer is Unauthorized }
    }

    example issued_key_stops_at_quota {
      when {
        let issued = createKey("acme", 1)
        let first = forward(issued.key, "one")
        let second = forward(issued.key, "two")
      }
      then {
        first is Unavailable
        second is TooManyRequests
      }
    }
  }
}

service LogWriter : http {
  uses auth: identity
  uses events: queue
  uses analytics: olap(orderBy: "at")

  effects {
    allow analytics.append, analytics.select, auth.actor
    deny net, fs, exec
  }

  contract {
    public op pingLog() -> { ok: bool } {
      route: "GET /v1/ping"
      effects: none
      errors: none
      post: result.ok == true
    }

    auth op accessLog(tenant: string, limit: int = 20) -> list<AccessLog> {
      route: "GET /v1/access"
      effects: analytics.select
      errors: Invalid
      post: result != null
      on error Invalid: tenant != null
    }

    job writeAccessLog(id: string, tenant: string, apiKey: string,
                       method: string, path: string, status: int,
                       size: int, at: string) {
      on: events.access
      retry: 3
      effects: analytics.append
      errors: none
    }
  }
}

environment dev {
  bind auth -> keycloak(host: "idp", import: "realm.json")
  bind store -> redis(host: "kv", port: 6379)
  bind events -> redis(host: "queue", port: 6379)
  bind analytics -> clickhouse
  bind upstream -> endpoint(url: "http://upstream:9099")
  bind uuid -> local
  deploy docker
}

// The intended three-runtime split: the Node edge owns writes, Python reports
// over the same SQL rows, Go consumes the scan topic and keeps the live
// position in the kv store. arcod check refuses this layout today: A106
// reports the nested body as flat. Kept as the reproduction for the issue.
module parcel_network @0.1.0 {
  meta {
    owner: "@genry"
    status: "draft"
    since: "2026-11-30"
  }
}

use capability arcod.std.sql @1
use capability arcod.std.queue @1
use capability arcod.std.kv @1
use capability arcod.std.ids @1

type Parcel = {
  id: uuid,
  clientRef: string,
  status: string,
  codCents: int,
  createdAt: datetime
}

type Summary = {
  total: int,
  codCents: int
}

error Invalid

service Hub : http {
  uses store: sql(ttl: 31536000s)
  uses live: kv(ttl: 86400s)
  uses events: queue
  uses uuid: ids

  effects {
    allow store.insert, store.find, live.set, events.publish, uuid.new
  }

  contract {
    public op create(clientRef: string, codCents: int) -> Parcel {
      route: "POST /v1/parcels"
      effects: store.insert, uuid.new
      errors: Invalid
      post: result.id != null
      on error Invalid: clientRef != null
    }
  }
}

service Ledger : http {
  language: python
  uses store: sql(ttl: 31536000s)

  effects {
    allow store.count, store.aggregate
  }

  contract {
    public op summary() -> Summary {
      route: "GET /v1/summary"
      effects: store.count, store.aggregate
      post: result.total >= 0
    }
  }
}

service Relay : http {
  language: go
  uses live: kv(ttl: 86400s)
  uses events: queue

  effects {
    allow live.set
  }

  contract {
    public op ping() -> { ok: bool } {
      route: "GET /v1/relay/ping"
      post: result.ok
    }

    job relayScan(parcelId: string, zone: string, status: string) {
      on: events.scan
      retry: 2
      effects: live.set
      errors: none
    }
  }
}

environment dev {
  bind store -> postgres(host: "db", port: 5432)
  bind live -> redis(host: "kv", port: 6379)
  bind events -> redis(host: "kv", port: 6379)
  bind uuid -> local
  deploy docker
}

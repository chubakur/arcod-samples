module webhook_inbox @0.1.0 {
  meta {
    owner: "@genry"
    status: draft
    since: "2026-11-18"
  }
}

use capability arcod.std.kv @1
use capability arcod.std.ids @1
use capability arcod.std.queue @1

type EventId = uuid
type Event = {
  id: EventId,
  source: string,
  key: string,
  eventType: string,
  payload: string,
  status: string,
  attempts: int,
  failFirst: int,
  receivedAt: datetime,
  deliveredAt: datetime?
}
type Receipt = { event: Event, duplicate: bool }
type EventPage = { items: list<Event>, next: string? }
type Stats = { received: int, pending: int, retrying: int, delivered: int, dead: int }
type DeadView = { topic: string, total: int, ids: list<string>, errors: list<string> }

error Invalid
error NotFound
error Conflict

service WebhookInbox : http {
  uses store: kv(ttl: 2592000s, consistency: strong)
  uses uuid: ids
  uses events: queue

  effects {
    allow store.insert, store.find, store.update, store.count, uuid.new, events.publish, events.dead
  }

  rules {
    unique Event.(source, key)
  }

  contract {
    public op ingest(source: string, key: string, eventType: string, payload: string, failFirst: int?) -> Receipt {
      route: "POST /v1/hooks/:source"
      effects: store.insert, store.find, uuid.new, events.publish
      errors: Invalid, Conflict
      post: result != null
      on error Invalid: source != null
      on error Conflict: source != null
    }

    public op getEvent(id: EventId) -> Event {
      route: "GET /v1/events/:id"
      effects: store.find
      errors: NotFound
      post: result != null
      on error NotFound: id != null
    }

    public op listEvents(source: string?, status: string?, limit: int?) -> EventPage {
      route: "GET /v1/events"
      effects: store.find
      post: result.items != null
    }

    public op redeliver(id: EventId) -> Event {
      route: "POST /v1/events/:id/redeliver"
      effects: store.find, store.update, events.publish
      errors: NotFound
      post: result != null
      on error NotFound: id != null
    }

    public op stats() -> Stats {
      route: "GET /v1/stats"
      effects: store.count
      post: result != null
    }

    public op dead() -> DeadView {
      route: "GET /v1/dead"
      effects: events.dead
      errors: none
      post: result.total >= 0
    }

    job deliver(eventId: string) {
      on: events.deliveries
      retry: 2
      effects: store.find, store.update
    }
  }

  examples {
    example ingest_and_duplicate {
      when {
        let first = ingest("github", "delivery-1", "push", "{}", 0)
        let second = ingest("github", "delivery-1", "push", "{}", 0)
        let stored = getEvent(first.event.id)
      }
      then {
        first.duplicate == false
        second.duplicate == true
        stored.key == "delivery-1"
      }
    }

    example rejects_empty_type {
      when {
        let e = ingest("github", "delivery-2", "", "{}", 0)
      }
      then {
        e is Invalid
      }
    }
  }
}

environment dev {
  bind store -> redis(host: "kv", port: 6379)
  bind uuid -> local
  bind events -> redis(host: "queue", port: 6379)
  deploy docker
}

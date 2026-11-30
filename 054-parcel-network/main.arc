module parcel_network @0.1.0 {
  meta {
    owner: "@genry"
    status: "draft"
    since: "2026-11-30"
  }
}

use capability arcod.std.sql @1
use capability arcod.std.queue @1
use capability arcod.std.blob @1
use capability arcod.std.kv @1
use capability arcod.std.mail @1
use capability arcod.std.ids @1

type ParcelId = uuid
type Money = int

// The control row. clientRef is the sender's idempotency key, so a retried
// create answers the same parcel instead of a duplicate. scans is a counter
// moved by updateWhere, never read-modify-write.
type Parcel = {
  id: ParcelId,
  clientRef: string,
  sender: string,
  email: string,
  zone: string,
  codCents: Money,
  status: string,
  scans: int,
  createdAt: datetime,
  deliveredAt: datetime?,
  notifiedAt: datetime?
}

type Scan = {
  id: uuid,
  parcelId: string,
  clientScanId: string,
  zone: string,
  status: string,
  at: datetime
}

// What the relay job wrote into the kv store; the API reads it through the
// alias. A string instant keeps the record readable from any language.
type Live = {
  zone: string,
  status: string,
  at: string
}

type ParcelView = {
  parcel: Parcel,
  live: Live?
}

type Stats = {
  parcels: int,
  delivered: int,
  codCents: int,
  dead: int
}

error Invalid
error NotFound
error Conflict

// The public edge. One service owns the write path; two jobs run behind it:
// relayScan keeps the last live position in the kv store, notify turns a
// delivered event into a letter. State is SQL, cache and queue are the alias,
// objects and the mailbox are separate systems.
service Hub : http {
  uses store: sql(ttl: 31536000s)
  uses live: kv(ttl: 86400s)
  uses events: queue
  uses files: blob
  uses mail: mail
  uses uuid: ids

  effects {
    allow store.insert, store.fetch, store.find, store.update, store.updateWhere,
          store.count, store.aggregate,
          live.get, live.set,
          events.publish, events.dead,
          files.putBytes, files.getBytes,
          mail.send, uuid.new
  }

  rules {
    unique Parcel.clientRef
    unique Scan.(parcelId, clientScanId)
    index Parcel.status
    index Scan.parcelId
  }

  contract {
    // Idempotent by clientRef: the first create is 201, a repeat is 200 with
    // the same body. The label bytes go to object storage once, under a key.
    public op create(clientRef: string, sender: string, email: string, zone: string, codCents: Money) -> Parcel {
      route: "POST /v1/parcels"
      status: created 201, existed 200
      effects: store.find, store.insert, files.putBytes, uuid.new
      errors: Invalid, Conflict
      post: result.id != null
      on error Invalid: clientRef != null
      on error Conflict: clientRef != null
    }

    // The scan is the event: insert, counter and publish. A repeated
    // clientScanId returns the stored scan, not a second event.
    public op scan(id: ParcelId, clientScanId: string, zone: string, status: string) -> Scan {
      route: "POST /v1/parcels/:id/scans"
      status: created 201, existed 200
      effects: store.fetch, store.find, store.insert, store.updateWhere, events.publish, uuid.new
      errors: NotFound, Conflict, Invalid
      post: result.id != null
      on error NotFound: id != null
      on error Invalid: clientScanId != null
    }

    // The parcel plus what the relay job last wrote into the kv store. A scan
    // the relay has not processed yet leaves live null; the API never guesses.
    public op get(id: ParcelId) -> ParcelView {
      route: "GET /v1/parcels/:id"
      effects: store.fetch, live.get
      errors: NotFound
      post: result.parcel.id != null
      on error NotFound: id != null
    }

    // A real download: bytes from object storage, declared type and name.
    public op label(id: ParcelId) -> bytes {
      route: "GET /v1/parcels/:id/label"
      file: "text/plain", "label.txt"
      effects: store.fetch, files.getBytes
      errors: NotFound
      post: result != null
      on error NotFound: id != null
    }

    // Delivered is an action on an existing parcel, not a creation: 200.
    public op deliver(id: ParcelId) -> Parcel {
      route: "POST /v1/parcels/:id/deliver"
      status: 200
      effects: store.fetch, store.update, events.publish
      errors: NotFound, Conflict
      post: result.id != null
      on error NotFound: id != null
      on error Conflict: id != null
    }

    // The aggregate is one SQL statement; the dead-letter list comes from the
    // queue alias. No table scan in the body.
    public op stats() -> Stats {
      route: "GET /v1/stats"
      effects: store.count, store.aggregate, events.dead
      post: result.parcels >= 0
    }

    // A failed relay message must be visible, not only in the broker.
    public op dead() -> list<string> {
      route: "GET /v1/dead"
      effects: events.dead
      post: result != null
    }

    // Test helper: publish the same scan path again; the relay write is
    // idempotent because the key is derived from the parcel.
    public op replay(id: ParcelId) -> { queued: bool } {
      route: "POST /v1/admin/replay/:id"
      status: 200
      effects: store.fetch, events.publish
      errors: NotFound
      post: result.queued
      on error NotFound: id != null
    }

    // The live-position consumer. A bare job has nothing to return, but the
    // body answers an object so a skipped path is still explicit.
    job relayScan(parcelId: string, zone: string, status: string) {
      on: events.scan
      retry: 2
      effects: live.set
      errors: none
    }

    // The delivered consumer. Returning an object keeps the ack path obvious.
    job notify(parcelId: string) {
      on: events.delivered
      retry: 1
      effects: store.fetch, store.update, mail.send
      errors: none
    }
  }
}

environment dev {
  bind store -> postgres(host: "db", port: 5432)
  bind live -> redis(host: "kv", port: 6379)
  bind events -> redis(host: "kv", port: 6379)
  bind files -> s3(host: "s3", port: 9000)
  bind mail -> mailpit
  bind uuid -> local
  deploy docker
}

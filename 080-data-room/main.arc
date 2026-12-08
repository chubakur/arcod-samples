module data_room @0.1.0 {
  meta {
    owner: "@genry"
    status: draft
    since: "2026-12-08"
  }
}

use capability arcod.std.sql @1
use capability arcod.std.kv @1
use capability arcod.std.queue @1
use capability arcod.std.blob @1
use capability arcod.std.olap @1
use capability arcod.std.stream @1
use capability arcod.std.mail @1
use capability arcod.std.identity @1
use capability arcod.std.hash @1
use capability arcod.std.ids @1

// Data Room: a due-diligence vault for M&A deals.
//
// A room owns documents. An upload streams the object into S3 (the body is
// base64 in JSON because a bytes parameter is text, the service decodes it and
// feeds 256 KiB slices to a multipart upload), records the digest in Postgres
// and asks Go to inspect the object. The Go inspector opens the object as a
// stream, hashes it, looks for a marker, writes the Document row with the Go
// record verbs, appends one audit row to ClickHouse with an idempotency key and
// publishes the verdict. The Node consumer dedupes the verdict with a TTL
// counter, finalizes the document and mails the owner when it is flagged.
//
// Publishing a document is a saga whose steps are internal ops: seal, certify,
// announce. None of them is an HTTP door. The announce step also publishes on
// the room websocket topic. A room export is a JSON snapshot in S3; the Python
// indexer turns it into a CSV manifest with the csv module and publishes back.
//
// External systems: PostgreSQL, Redis (queue + kv + stream), MinIO/S3,
// ClickHouse, Keycloak, Mailpit. Three runtimes, four consumers (two Node, one
// Go, one Python).

type Room = {
  id: string,
  name: string,
  ownerId: string,
  ownerEmail: email,
  phase: string,
  docs: int,
  bytes: int,
  exportKey: string,
  createdAt: datetime,
  updatedAt: datetime
}
type RoomAck = { id: string, name: string, phase: string }
type Document = {
  id: string,
  roomId: string,
  title: string,
  filename: string,
  contentType: string,
  objectKey: string,
  sizeBytes: int,
  sha256: string,
  inspectorSha256: string,
  digestMatch: bool,
  version: int,
  phase: string,
  scanNote: string,
  createdAt: datetime,
  updatedAt: datetime
}
type DocAck = { id: string, roomId: string, phase: string, sha256: string }
type Certificate = {
  id: string,
  documentId: string,
  roomId: string,
  digest: string,
  issuedAt: datetime
}
type Manifest = {
  id: string,
  roomId: string,
  rows: int,
  clean: int,
  flagged: int,
  totalBytes: int,
  reportKey: string,
  createdAt: datetime
}
type ManifestAck = { roomId: string, queued: bool }
type AuditEvent = {
  id: string,
  roomId: string,
  documentId: string,
  kind: string,
  actor: string,
  at: datetime
}
type RoomStats = {
  rooms: int,
  documents: int,
  published: int,
  flagged: int,
  bytes: int,
  audits: int
}
type Failure = { id: string, step: string, error: string }

error Unauthorized
error Forbidden
error NotFound
error Invalid
error Conflict

service Api : http {
  uses store: sql
  uses cache: kv(ttl: 3600s)
  uses hashes: hash
  uses events: queue
  uses files: blob
  uses live: stream
  uses analytics: olap(orderBy: "at")
  uses mail: mail
  uses auth: identity
  uses uuid: ids

  effects {
    allow store.insert, store.fetch, store.find, store.update, store.updateWhere,
          store.count, store.aggregate, store.remove,
          cache.counter, cache.get, cache.set,
          events.publish,
          files.putStream, files.getStream, files.getBytes, files.put,
          live.publish,
          analytics.append, analytics.select,
          mail.send, hashes.digest, auth.actor, uuid.new
    deny net, fs, exec
  }

  contract {
    public op ping() -> { ok: bool } {
      route: "GET /v1/ping"
      status: 200
      errors: none
      post: result.ok
    }

    auth op createRoom(name: string) -> RoomAck {
      route: "POST /v1/rooms"
      status: 201
      effects: store.insert, auth.actor, uuid.new
      errors: Unauthorized, Invalid
      post: result.id != null
      on error Unauthorized: name != null
      on error Invalid: name != null
    }

    auth op listRooms() -> list<Room> {
      route: "GET /v1/rooms"
      status: 200
      effects: store.find, auth.actor
      errors: Unauthorized
      post: result != null
      on error Unauthorized: result != null
    }

    // content is base64: a bytes parameter travels as a JSON string, so the
    // body decodes it before the digest and the multipart upload see bytes.
    auth op uploadDocument(content: bytes(min: 1, max: 16mb), roomId: string, title: string, filename: string, contentType: string) -> DocAck {
      route: "POST /v1/rooms/:roomId/documents"
      status: 201
      effects: store.fetch, store.insert, store.update, store.updateWhere,
               files.putStream, analytics.append,
               events.publish, auth.actor, uuid.new
      errors: Unauthorized, Forbidden, NotFound, Invalid
      post: result.id != null
      on error Unauthorized: roomId != null
      on error Forbidden: roomId != null
      on error NotFound: roomId != null
      on error Invalid: roomId != null
    }

    auth op getDocument(documentId: string) -> Document {
      route: "GET /v1/documents/:documentId"
      status: 200
      effects: store.fetch, auth.actor
      errors: Unauthorized, NotFound, Forbidden
      post: result.id != null
      on error Unauthorized: documentId != null
      on error NotFound: documentId != null
      on error Forbidden: documentId != null
    }

    auth op downloadDocument(documentId: string) -> bytes {
      route: "GET /v1/documents/:documentId/content"
      file: "application/octet-stream", "document.bin"
      effects: store.fetch, files.getStream, auth.actor
      errors: Unauthorized, NotFound, Forbidden, Conflict
      post: result != null
      on error Unauthorized: documentId != null
      on error NotFound: documentId != null
      on error Forbidden: documentId != null
      on error Conflict: documentId != null
    }

    // Re-publish the inspection of the same version. The Go audit row is
    // appended with the same idempotency key, so ClickHouse keeps one row.
    auth op rescanDocument(documentId: string) -> DocAck {
      route: "POST /v1/documents/:documentId/rescan"
      status: 202
      effects: store.fetch, store.update, events.publish, auth.actor
      errors: Unauthorized, NotFound, Forbidden, Conflict
      post: result.id != null
      on error Unauthorized: documentId != null
      on error NotFound: documentId != null
      on error Forbidden: documentId != null
      on error Conflict: documentId != null
    }

    auth op publishDocument(documentId: string) -> DocAck {
      route: "POST /v1/documents/:documentId/publish"
      status: 202
      effects: store.fetch, events.publish, auth.actor
      errors: Unauthorized, NotFound, Forbidden, Conflict
      post: result.id != null
      on error Unauthorized: documentId != null
      on error NotFound: documentId != null
      on error Forbidden: documentId != null
      on error Conflict: documentId != null
    }

    auth op getCertificate(documentId: string) -> Certificate {
      route: "GET /v1/documents/:documentId/certificate"
      status: 200
      effects: store.fetch, auth.actor
      errors: Unauthorized, NotFound, Forbidden
      post: result.id != null
      on error Unauthorized: documentId != null
      on error NotFound: documentId != null
      on error Forbidden: documentId != null
    }

    // The export is a JSON snapshot in S3; Python turns it into a CSV.
    auth op requestManifest(roomId: string) -> ManifestAck {
      route: "POST /v1/rooms/:roomId/manifest"
      status: 202
      effects: store.fetch, store.find, store.update, files.put,
               events.publish, auth.actor, uuid.new
      errors: Unauthorized, Forbidden, NotFound
      post: result.roomId != null
      on error Unauthorized: roomId != null
      on error Forbidden: roomId != null
      on error NotFound: roomId != null
    }

    auth op getManifest(roomId: string) -> bytes {
      route: "GET /v1/rooms/:roomId/manifest"
      file: "text/csv", "manifest.csv"
      effects: store.fetch, files.getBytes, auth.actor
      errors: Unauthorized, Forbidden, NotFound, Conflict
      post: result != null
      on error Unauthorized: roomId != null
      on error Forbidden: roomId != null
      on error NotFound: roomId != null
      on error Conflict: roomId != null
    }

    auth op audit(roomId: string) -> list<AuditEvent> {
      route: "GET /v1/rooms/:roomId/audit"
      status: 200
      effects: store.fetch, analytics.select, auth.actor
      errors: Unauthorized, Forbidden, NotFound
      post: result != null
      on error Unauthorized: roomId != null
      on error Forbidden: roomId != null
      on error NotFound: roomId != null
    }

    auth op stats() -> RoomStats {
      route: "GET /v1/stats"
      status: 200
      effects: store.count, store.aggregate, analytics.select, auth.actor
      errors: Unauthorized
      post: result.rooms >= 0
      on error Unauthorized: result != null
    }

    auth stream op canJoin(topic: string) -> bool {
      errors: Unauthorized
      post: result != null
    }

    // The verdict consumer. The TTL counter is the dedupe marker: a message
    // delivered twice finds the key and does nothing.
    job finalize(documentId: string, roomId: string, verdict: string, bytes: int, findings: string, sha256: string, occurredAt: string) {
      on: events.doc_scanned
      retry: 3
      effects: store.fetch, store.update, cache.counter,
               analytics.append, mail.send
      errors: none
    }

    // One saga per publish request, driven by the queue.
    job drivePublish(documentId: string) {
      on: events.publish_requested
      saga: publish_document
      on failure: recordFailure
    }

    // Python finished the CSV; attach it to the room and mail the owner.
    job attachManifest(roomId: string, reportKey: string, rows: int, clean: int, flagged: int, totalBytes: int) {
      on: events.manifest_ready
      retry: 3
      effects: store.fetch, store.insert, store.update, mail.send
      errors: none
    }

    // The saga's terminal state is a row, not only a log line.
    op recordFailure(step: string, error: string) -> Failure {
      route: "POST /v1/failures"
      status: 201
      effects: store.insert, uuid.new
      errors: Invalid
      post: result.id != null
      on error Invalid: step != null
    }

    // ---- saga steps: no route, no client, in-process only ----
    internal op sealDocument(documentId: string) -> DocAck {
      effects: store.fetch, store.update
      errors: NotFound
      post: result.id != null
    }

    internal op unsealDocument(documentId: string) -> DocAck {
      effects: store.fetch, store.update
      errors: NotFound
      post: result.id != null
    }

    internal op certifyDocument(documentId: string) -> DocAck {
      effects: store.fetch, store.update, store.insert, uuid.new
      errors: NotFound
      post: result.id != null
    }

    internal op revokeCertification(documentId: string) -> DocAck {
      effects: store.fetch, store.update, store.remove
      errors: NotFound
      post: result.id != null
    }

    internal op announceDocument(documentId: string) -> DocAck {
      effects: store.fetch, store.update, live.publish, mail.send
      errors: NotFound
      post: result.id != null
    }
  }

  saga publish_document {
    step seal { call: sealDocument compensate: unsealDocument }
    step certify { call: certifyDocument compensate: revokeCertification }
    step announce { call: announceDocument }
  }
}

// The Go inspector streams the object from S3, hashes it, looks for a marker,
// writes the Document row with the Go record verbs and appends one ClickHouse
// audit row with an idempotency key. It owns no queue consumer outside scan.
service Inspector : http {
  language: go
  uses store: sql
  uses hashes: hash
  uses files: blob
  uses analytics: olap(orderBy: "at")
  uses events: queue

  effects {
    allow store.fetch, store.update, hashes.digest,
          files.getStream,
          analytics.append,
          events.publish
  }

  contract {
    public op ping() -> { ok: bool } {
      route: "GET /v1/ping"
      status: 200
      errors: none
      post: result.ok
    }

    job scan(documentId: string, roomId: string, objectKey: string, declaredBytes: int, occurredAt: string) {
      on: events.doc_requested
      retry: 3
      effects: store.fetch, store.update, files.getStream, analytics.append, events.publish
      errors: none
    }
  }
}

// The Python indexer turns the room snapshot into a CSV with the csv module,
// computes the totals and publishes back. It owns no table.
service Indexer : http {
  language: python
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

    job manifest(roomId: string, exportKey: string) {
      on: events.manifest_requested
      retry: 3
      effects: files.get, files.put, events.publish
      errors: none
    }
  }
}

environment dev {
  bind store -> postgres(host: "db", port: 5432)
  bind cache -> redis(host: "queue", port: 6379)
  bind events -> redis(host: "queue", port: 6379)
  bind live -> redis(host: "queue", port: 6379)
  bind files -> s3(host: "s3", port: 9000)
  bind analytics -> clickhouse(host: "olap", port: 8123)
  bind mail -> mailpit
  bind hashes -> local
  bind auth -> keycloak(host: "idp", import: "realm.json")
  bind uuid -> local
  deploy docker
}

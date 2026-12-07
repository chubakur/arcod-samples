module backup_vault @0.1.0 {
  meta {
    owner: "@genry"
    status: draft
    since: "2026-12-07"
  }
}

use capability arcod.std.sql @1
use capability arcod.std.kv @1
use capability arcod.std.queue @1
use capability arcod.std.blob @1
use capability arcod.std.mail @1
use capability arcod.std.identity @1
use capability arcod.std.ids @1
use capability arcod.std.hash @1

// Backup Vault: an incremental snapshot service with content-addressed
// chunks and a real verification step.
//
//   Api (Node)      the door and the only SQL writer: sources, snapshots,
//                   restore jobs, stats and the customer email. It writes the
//                   uploaded object, then schedules the chunker. Its finalize
//                   job consumes the verdict, and its restore job rebuilds an
//                   object from chunks and checks the whole-file digest.
//   Chunker (Go)    consumes snapshot_requested: reads the object bytes from
//                   S3, cuts fixed 64 KiB chunks, hashes each with sha256,
//                   stores only chunks that do not exist yet, writes a
//                   manifest and publishes snapshot_chunked.
//   Verifier (Py)   consumes snapshot_chunked: reads every chunk back from S3,
//                   recomputes sha256 with hashlib, writes a verification
//                   report and publishes snapshot_verified.
//
// Five external systems: PostgreSQL, Redis (kv + queue), MinIO/S3, Keycloak
// and Mailpit. Three languages, two background consumers and one restore job.

type Payload = bytes(min: 1, max: 64kb)

type Source = {
  id: string,
  ownerId: string,
  ownerEmail: email,
  name: string,
  description: string,
  phase: string,
  createdAt: datetime
}
type SourceAck = { id: string, name: string, phase: string }
type Snapshot = {
  id: string,
  sourceId: string,
  ownerId: string,
  ownerEmail: email,
  phase: string,
  sourceKey: string,
  manifestKey: string,
  reportKey: string,
  sizeBytes: int,
  chunkCount: int,
  storedBytes: int,
  savedBytes: int,
  wholeDigest: string,
  verified: bool,
  createdAt: datetime,
  updatedAt: datetime
}
type SnapshotAck = { id: string, phase: string, sizeBytes: int, wholeDigest: string }
type SnapshotCreated = { accepted: bool, snapshotId: string }
type Restore = {
  id: string,
  snapshotId: string,
  ownerId: string,
  ownerEmail: email,
  phase: string,
  targetKey: string,
  sizeBytes: int,
  digest: string,
  createdAt: datetime,
  updatedAt: datetime
}
type RestoreAck = { id: string, snapshotId: string, phase: string }
type RestoreCreated = { accepted: bool, restoreId: string }
type VaultStats = {
  sources: int,
  snapshots: int,
  verified: int,
  storedBytes: int,
  savedBytes: int,
  dedupPercent: int
}
type Verification = {
  snapshotId: string,
  ok: bool,
  chunks: int,
  bytes: int,
  badDigest: string,
  at: string
}

error Unauthorized
error Forbidden
error NotFound
error Invalid
error Conflict

service Api : http {
  uses store: sql
  uses cache: kv(ttl: 86400s)
  uses events: queue
  uses files: blob
  uses mail: mail
  uses auth: identity
  uses uuid: ids
  uses hashes: hash

  effects {
    allow store.insert, store.fetch, store.find, store.update, store.count,
          store.aggregate,
          cache.get, cache.set,
          events.publish,
          files.put, files.get, files.getBytes, files.putBytes,
          mail.send, auth.actor, uuid.new, hashes.digest
    deny net, fs, exec
  }

  contract {
    public op ping() -> { ok: bool } {
      route: "GET /v1/ping"
      status: 200
      errors: none
      post: result.ok
    }

    auth op createSource(name: string, description: string) -> SourceAck {
      route: "POST /v1/sources"
      status: 201
      effects: store.insert, auth.actor, uuid.new, mail.send
      errors: Unauthorized, Invalid
      post: result.id != null
      on error Unauthorized: name != null
      on error Invalid: name != null
    }

    auth op listSources() -> list<Source> {
      route: "GET /v1/sources"
      status: 200
      effects: store.find, auth.actor
      errors: Unauthorized
      post: result != null
      on error Unauthorized: result != null
    }

    // The request carries the object once; the API writes it to S3 and the
    // chunker never sees the bytes in a queue message.
    auth op createSnapshot(content: Payload, sourceId: string) -> SnapshotAck {
      route: "POST /v1/sources/:sourceId/snapshots"
      status: 202
      effects: store.fetch, store.insert, files.put, events.publish,
               auth.actor, uuid.new, hashes.digest
      errors: Unauthorized, Invalid, NotFound, Forbidden
      post: result.id != null
      on error Unauthorized: sourceId != null
      on error Invalid: content != null
      on error NotFound: sourceId != null
      on error Forbidden: sourceId != null
    }

    auth op getSnapshot(snapshotId: string) -> Snapshot {
      route: "GET /v1/snapshots/:snapshotId"
      status: 200
      effects: store.fetch, auth.actor
      errors: Unauthorized, NotFound, Forbidden
      post: result.id != null
      on error Unauthorized: snapshotId != null
      on error NotFound: snapshotId != null
      on error Forbidden: snapshotId != null
    }

    auth op listSnapshots(sourceId: string) -> list<Snapshot> {
      route: "GET /v1/snapshots"
      status: 200
      effects: store.find, auth.actor
      errors: Unauthorized, Invalid
      post: result != null
      on error Unauthorized: sourceId != null
      on error Invalid: sourceId != null
    }

    auth op requestRestore(snapshotId: string) -> RestoreAck {
      route: "POST /v1/snapshots/:snapshotId/restores"
      status: 202
      effects: store.fetch, store.insert, events.publish, auth.actor, uuid.new
      errors: Unauthorized, NotFound, Forbidden, Conflict
      post: result.id != null
      on error Unauthorized: snapshotId != null
      on error NotFound: snapshotId != null
      on error Forbidden: snapshotId != null
      on error Conflict: snapshotId != null
    }

    auth op getRestore(restoreId: string) -> Restore {
      route: "GET /v1/restores/:restoreId"
      status: 200
      effects: store.fetch, auth.actor
      errors: Unauthorized, NotFound, Forbidden
      post: result.id != null
      on error Unauthorized: restoreId != null
      on error NotFound: restoreId != null
      on error Forbidden: restoreId != null
    }

    // A real download: the restored object comes back as bytes, not as a JSON
    // wrapper around base64.
    auth op downloadRestore(restoreId: string) -> bytes {
      route: "GET /v1/restores/:restoreId/download"
      file: "application/octet-stream", "restore.bin"
      effects: store.fetch, files.getBytes, auth.actor
      errors: Unauthorized, NotFound, Forbidden, Conflict
      post: result != null
      on error Unauthorized: restoreId != null
      on error NotFound: restoreId != null
      on error Forbidden: restoreId != null
      on error Conflict: restoreId != null
    }

    auth op stats() -> VaultStats {
      route: "GET /v1/stats"
      status: 200
      effects: store.count, store.aggregate, auth.actor
      errors: Unauthorized
      post: result.sources >= 0
      on error Unauthorized: result != null
    }

    // The chunker's verdict comes back here; a verified snapshot becomes
    // visible to restore, a bad one stays failed and the owner is told.
    job finalizeSnapshot(snapshotId: string, ok: bool, chunks: int, storedBytes: int, savedBytes: int, manifestKey: string, reportKey: string, at: string) {
      on: events.snapshot_verified
      retry: 3
      effects: store.fetch, store.update, mail.send
      errors: none
    }

    // Rebuild the object from the manifest, check the whole-file digest and
    // only then publish the restore as ready.
    job restoreObject(restoreId: string, snapshotId: string, manifestKey: string, at: string) {
      on: events.restore_requested
      retry: 3
      effects: store.fetch, store.update, files.get, files.getBytes, files.putBytes,
               mail.send, hashes.digest
      errors: none
    }
  }
}

service Chunker : http {
  language: go
  uses files: blob
  uses counters: kv
  uses events: queue
  uses hashes: hash

  effects {
    allow files.getBytes, files.putBytes, files.stat,
          counters.counter, counters.get, counters.set,
          events.publish, hashes.digest
  }

  contract {
    public op ping() -> { ok: bool } {
      route: "GET /v1/ping"
      status: 200
      errors: none
      post: result.ok
    }

    job chunk(snapshotId: string, sourceKey: string, sizeBytes: int, wholeDigest: string, at: string) {
      on: events.snapshot_requested
      retry: 3
      effects: files.getBytes, files.putBytes, files.stat,
               counters.counter, counters.get, counters.set,
               events.publish, hashes.digest
      errors: none
    }
  }
}

service Verifier : http {
  language: python
  uses files: blob
  uses events: queue

  effects {
    allow files.get, files.getBytes, files.put, events.publish
  }

  contract {
    public op ping() -> { ok: bool } {
      route: "GET /v1/ping"
      status: 200
      errors: none
      post: result.ok
    }

    job verify(snapshotId: string, manifestKey: string, wholeDigest: string, storedBytes: int, savedBytes: int, at: string) {
      on: events.snapshot_chunked
      retry: 3
      effects: files.get, files.getBytes, files.put, events.publish
      errors: none
    }
  }
}

environment dev {
  bind store -> postgres(host: "db", port: 5432)
  bind cache -> redis(host: "queue", port: 6379)
  bind counters -> redis(host: "queue", port: 6379)
  bind events -> redis(host: "queue", port: 6379)
  bind files -> s3(host: "s3", port: 9000)
  bind mail -> mailpit
  bind auth -> keycloak(host: "idp", import: "realm.json")
  bind uuid -> local
  bind hashes -> local
  deploy docker
}

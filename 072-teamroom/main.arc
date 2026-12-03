module teamroom @0.1.0 {
  meta {
    owner: "@genry"
    status: draft
    since: "2026-12-03"
  }
}

use capability arcod.std.sql @1
use capability arcod.std.kv @1
use capability arcod.std.queue @1
use capability arcod.std.stream @1
use capability arcod.std.blob @1
use capability arcod.std.mail @1
use capability arcod.std.identity @1
use capability arcod.std.hash @1
use capability arcod.std.ids @1

// TeamRoom: a small collaboration workspace with a live room, attachments in
// the object store and an archive built by a second runtime.
//
//   Api (Node)      the public door and the only SQL writer: rooms, invites,
//                   members, comments, presence, attachments, the archive
//                   request and the digest request. It publishes comment and
//                   presence events on the room websocket topic.
//   Archiver (Go)   a consumer on room_archived: it hashes the assembled
//                   markdown, writes the snapshot to S3 and publishes
//                   archive_ready. It owns no table.
//   Tally (Python)  two consumers: activity_recorded keeps per-room counters in
//                   Redis, digest_requested turns those counters into a text
//                   digest and publishes digest_ready. It owns no table.
//
// Seven providers (postgres, redis for kv + queue + stream, s3, mailpit,
// keycloak, local hash, local ids); five external systems (Postgres, Redis,
// MinIO, Keycloak, Mailpit). Three languages, four consumers.

type Room = {
  id: string,
  ownerId: string,
  ownerEmail: email,
  slug: string,
  title: string,
  phase: string,
  commentCount: int,
  attachmentCount: int,
  archiveKey: string,
  archiveHash: string,
  archiveBytes: int,
  digest: string,
  createdAt: datetime,
  updatedAt: datetime,
  archivedAt: datetime?
}

type RoomView = {
  id: string,
  ownerId: string,
  slug: string,
  title: string,
  phase: string,
  commentCount: int,
  attachmentCount: int,
  archiveKey: string,
  archiveHash: string,
  archiveBytes: int,
  digest: string,
  createdAt: datetime,
  updatedAt: datetime,
  archivedAt: datetime?
}

type Member = {
  id: string,
  roomId: string,
  userId: string,
  email: email,
  name: string,
  role: string,
  joinedAt: datetime
}

type Invite = {
  id: string,
  roomId: string,
  email: email,
  code: string,
  invitedBy: string,
  createdAt: datetime,
  usedAt: datetime?
}

type Comment = {
  id: string,
  roomId: string,
  authorId: string,
  authorName: string,
  text: string,
  mentions: int,
  createdAt: datetime
}

type Attachment = {
  id: string,
  roomId: string,
  name: string,
  contentType: string,
  size: int,
  blobKey: string,
  uploadedBy: string,
  createdAt: datetime
}

type Presence = {
  id: string,
  roomId: string,
  userId: string,
  name: string,
  lastSeenAt: int,
  expiresAt: int,
  createdAt: datetime
}

type RoomPresence = {
  roomId: string,
  online: int,
  users: list<string>,
  at: datetime
}

type ArchiveAccepted = {
  roomId: string,
  phase: string,
  queued: bool
}

type DigestAccepted = {
  roomId: string,
  queued: bool
}

type InviteSent = {
  sent: bool,
  expiresAt: int
}

type RoomStats = {
  rooms: int,
  comments: int,
  attachments: int,
  archived: int,
  online: int
}

error Invalid
error Unauthorized
error Forbidden
error NotFound
error Conflict
error Unavailable

service Api : http {
  uses store: sql(ttl: 31536000s)
  uses events: queue
  uses live: stream
  uses files: blob
  uses mail: mail
  uses auth: identity
  uses uuid: ids

  effects {
    allow store.insert, store.fetch, store.find, store.update, store.count, store.remove,
          events.publish,
          live.publish,
          files.put, files.getBytes,
          mail.send,
          auth.actor, uuid.new
    deny net, fs, exec
  }

  rules {
    unique Room.slug
    unique Member.(roomId, userId)
    unique Presence.(roomId, userId)
    unique Invite.code
    index Comment.roomId
    index Attachment.roomId
    index Presence.roomId
    index Invite.roomId
  }

  contract {
    public op ping() -> { ok: bool } {
      route: "GET /v1/ping"
      status: 200
      errors: none
      post: result.ok
    }

    // The owner is the verified caller; the address comes from the token.
    auth op createRoom(title: string, slug: string) -> Room {
      route: "POST /v1/rooms"
      status: 201
      errors: Unauthorized, Invalid, Conflict
      post: result.id != null
      on error Unauthorized: slug != null
      on error Invalid: slug != null
      on error Conflict: slug != null
    }

    auth op showRoom(roomId: string) -> RoomView {
      route: "GET /v1/rooms/:roomId"
      status: 200
      errors: Unauthorized, NotFound, Forbidden
      post: result.id != null
      on error Unauthorized: roomId != null
      on error NotFound: roomId != null
      on error Forbidden: roomId != null
    }

    // An invite is a one-time code mailed to the address. The body never sees
    // the code: the letter is the delivery channel.
    auth op invite(roomId: string, email: email) -> InviteSent {
      route: "POST /v1/rooms/:roomId/invites"
      status: 200
      errors: Unauthorized, Invalid, NotFound, Forbidden, Conflict
      post: result.sent
      on error Unauthorized: email != null
      on error Invalid: email != null
      on error NotFound: roomId != null
      on error Forbidden: roomId != null
    }

    // The caller must be the invited address and present the mailed code. A
    // second join is idempotent and answers the existing member row.
    auth op join(roomId: string, code: string) -> Member {
      route: "POST /v1/rooms/:roomId/join"
      status: 201
      errors: Unauthorized, Invalid, NotFound, Forbidden, Conflict
      post: result.id != null
      on error Unauthorized: roomId != null
      on error Invalid: code != null
      on error NotFound: roomId != null
      on error Forbidden: code != null
      on error Conflict: code != null
    }

    auth op comment(roomId: string, text: string) -> Comment {
      route: "POST /v1/rooms/:roomId/comments"
      status: 201
      effects: store.fetch, store.find, store.insert, store.update,
               events.publish, live.publish, uuid.new
      errors: Unauthorized, Invalid, NotFound, Forbidden
      post: result.id != null
      on error Unauthorized: roomId != null
      on error Invalid: text != null
      on error NotFound: roomId != null
      on error Forbidden: roomId != null
    }

    auth op upload(roomId: string, name: string, content: string) -> Attachment {
      route: "POST /v1/rooms/:roomId/attachments"
      status: 201
      effects: store.fetch, store.find, store.insert, store.update,
               files.put, events.publish, live.publish, uuid.new
      errors: Unauthorized, Invalid, NotFound, Forbidden
      post: result.id != null
      on error Unauthorized: roomId != null
      on error Invalid: name != null
      on error NotFound: roomId != null
      on error Forbidden: roomId != null
    }

    auth op attachmentFile(roomId: string, attachmentId: string) -> bytes {
      route: "GET /v1/rooms/:roomId/attachments/:attachmentId"
      status: 200
      effects: store.fetch, files.getBytes
      file: "text/plain", "attachment.txt"
      errors: Unauthorized, NotFound, Forbidden
      post: result != null
      on error Unauthorized: roomId != null
      on error NotFound: attachmentId != null
      on error Forbidden: roomId != null
    }

    // A heartbeat renews this user's row for two minutes and reports how many
    // rows are still live. The count also goes to the room websocket topic.
    auth op heartbeat(roomId: string) -> RoomPresence {
      route: "POST /v1/rooms/:roomId/presence"
      status: 200
      effects: store.fetch, store.find, store.insert, store.update, live.publish, uuid.new
      errors: Unauthorized, NotFound, Forbidden
      post: result.roomId != null
      on error Unauthorized: roomId != null
      on error NotFound: roomId != null
      on error Forbidden: roomId != null
    }

    auth op presence(roomId: string) -> RoomPresence {
      route: "GET /v1/rooms/:roomId/presence"
      status: 200
      effects: store.fetch, store.find
      errors: Unauthorized, NotFound, Forbidden
      post: result.roomId != null
      on error Unauthorized: roomId != null
      on error NotFound: roomId != null
      on error Forbidden: roomId != null
    }

    // The owner freezes the room: the API assembles the markdown and hands it
    // to the Go archiver, which writes the object and the hash.
    auth op archive(roomId: string) -> ArchiveAccepted {
      route: "POST /v1/rooms/:roomId/archive"
      status: 202
      effects: store.fetch, store.find, store.update, events.publish
      errors: Unauthorized, NotFound, Forbidden, Conflict
      post: result.queued
      on error Unauthorized: roomId != null
      on error NotFound: roomId != null
      on error Forbidden: roomId != null
      on error Conflict: roomId != null
    }

    auth op archiveFile(roomId: string) -> bytes {
      route: "GET /v1/rooms/:roomId/archive"
      status: 200
      effects: store.fetch, files.getBytes
      file: "text/markdown", "room.md"
      errors: Unauthorized, NotFound, Forbidden, Unavailable
      post: result != null
      on error Unauthorized: roomId != null
      on error NotFound: roomId != null
      on error Forbidden: roomId != null
      on error Unavailable: roomId != null
    }

    // The owner asks for a digest. Python reads its counters and answers with
    // the text; this service stores it and mails it.
    auth op digest(roomId: string) -> DigestAccepted {
      route: "POST /v1/rooms/:roomId/digest"
      status: 202
      effects: store.fetch, store.find, events.publish
      errors: Unauthorized, NotFound, Forbidden
      post: result.queued
      on error Unauthorized: roomId != null
      on error NotFound: roomId != null
      on error Forbidden: roomId != null
    }

    public op stats() -> RoomStats {
      route: "GET /v1/stats"
      status: 200
      effects: store.count, store.find
      errors: none
      post: result != null
    }

    job finalizeArchive(roomId: string, key: string, hash: string, bytes: int, ownerEmail: email) {
      on: events.archive_ready
      retry: 3
      effects: store.fetch, store.update, mail.send
      errors: none
    }

    job sendDigest(roomId: string, text: string, ownerEmail: email, comments: int, attachments: int) {
      on: events.digest_ready
      retry: 3
      effects: store.fetch, store.update, mail.send
      errors: none
    }
  }
}

// The archive builder. It has no SQL: the markdown arrives in the message, the
// object and the hash are its only outputs.
service Archiver : http {
  language: go
  uses files: blob
  uses events: queue
  uses signer: hash

  effects {
    allow files.put, events.publish, signer.digest
  }

  contract {
    public op ping() -> { ok: bool } {
      route: "GET /v1/ping"
      status: 200
      errors: none
      post: result.ok
    }

    job archive(roomId: string, title: string, markdown: string, ownerEmail: email) {
      on: events.room_archived
      retry: 2
      effects: files.put, events.publish, signer.digest
      errors: none
    }
  }
}

// The activity counter and digest writer. Its only state is Redis: counters at
// raw keys and the digest text under the Python kv envelope.
service Tally : http {
  language: python
  uses counters: kv
  uses events: queue

  effects {
    allow counters.counter, counters.get, counters.set,
          events.publish
  }

  contract {
    public op ping() -> { ok: bool } {
      route: "GET /v1/ping"
      status: 200
      errors: none
      post: result.ok
    }

    job tally(roomId: string, kind: string, mentions: int, at: string) {
      on: events.activity_recorded
      retry: 3
      effects: counters.counter, events.publish
      errors: none
    }

    job digest(roomId: string, ownerEmail: email) {
      on: events.digest_requested
      retry: 3
      effects: counters.counter, counters.get, counters.set, events.publish
      errors: none
    }
  }
}

environment dev {
  bind store -> postgres(host: "db", port: 5432)
  bind counters -> redis(host: "queue", port: 6379)
  bind events -> redis(host: "queue", port: 6379)
  bind live -> redis(host: "queue", port: 6379)
  bind files -> s3(host: "s3", port: 9000)
  bind mail -> mailpit
  bind auth -> keycloak(host: "idp", import: "realm.json")
  bind signer -> local
  bind uuid -> local
  deploy docker
}

module signing_desk @0.1.0 {
  meta {
    owner: "@genry"
    status: "draft"
    since: "2026-12-02"
  }
}

use capability arcod.std.sql @1
use capability arcod.std.queue @1
use capability arcod.std.kv @1
use capability arcod.std.blob @1
use capability arcod.std.mail @1
use capability arcod.std.identity @1
use capability arcod.std.ids @1

// E-signature desk: an owner assembles an envelope from a stored document and
// an ordered list of signers. Each signer gets a one-time token by mail; only
// the signer whose turn it is can sign, and every signature is checked by a Go
// policy guard before the Node edge seals it. A Python auditor writes the
// append-only hash chain to Postgres. When the last signer signs, the edge
// writes a certificate to S3 and mails every participant.
//
//   Node Api    -> Postgres, Redis (queue), S3, Keycloak, Mailpit
//   Go Guard    -> Redis kv + queue
//   Python Audit-> Postgres (AuditEntry), Redis kv + queue

type Envelope = {
  id: string,
  ownerId: string,
  title: string,
  documentKey: string,
  documentSha: string,
  state: string,
  currentIndex: int,
  signerCount: int,
  ownerEmail: email,
  expiresAt: datetime?,
  createdAt: datetime,
  completedAt: datetime?,
  certificateKey: string
}

type Signer = {
  id: string,
  envelopeId: string,
  position: int,
  name: string,
  email: email,
  role: string,
  state: string,
  token: string,
  signatureText: string,
  signatureHash: string,
  flags: string,
  signedAt: datetime?,
  createdAt: datetime
}

type AuditEntry = {
  id: string,
  envelopeId: string,
  seq: int,
  action: string,
  actor: string,
  detail: string,
  prevHash: string,
  hash: string,
  createdAt: datetime
}

type Invitation = {
  envelopeId: string,
  title: string,
  documentText: string,
  signerName: string,
  signerEmail: email,
  role: string,
  position: int,
  signerCount: int,
  state: string,
  expiresAt: datetime?
}

type EnvelopeDetail = {
  envelope: Envelope,
  signers: list<Signer>
}

type AuditView = {
  envelopeId: string,
  entries: list<AuditEntry>,
  count: int,
  valid: bool
}

type GuardStats = {
  envelopeId: string,
  seen: int,
  flagged: int,
  lastHash: string
}

error Unauthorized
error Invalid
error NotFound
error Forbidden
error Conflict
error Unavailable

service Api : http {
  uses store: sql
  uses events: queue
  uses files: blob
  uses mail: mail
  uses auth: identity
  uses uuid: ids

  effects {
    allow store.insert, store.fetch, store.find, store.update, store.count,
          events.publish,
          files.putBytes, files.getBytes,
          mail.send, auth.actor, uuid.new
    deny net, fs, exec
  }

  rules {
    unique Signer.token
    index Signer.envelopeId
    index Envelope.ownerId
    index AuditEntry.envelopeId
  }

  contract {
    auth op createEnvelope(title: string, documentText: string, ownerEmail: email) -> Envelope {
      route: "POST /v1/envelopes"
      status: 201
      errors: Invalid
      post: result.documentSha != null
      on error Invalid: title != null
    }

    // Signers are added one at a time so their order is explicit; the position
    // is assigned by the edge, never by the caller.
    auth op addSigner(envelopeId: string, name: string, email: email, role: string) -> Signer {
      route: "POST /v1/envelopes/:envelopeId/signers"
      status: 201
      errors: Invalid, NotFound, Forbidden, Conflict
      post: result.position >= 0
      on error Invalid: email != null
      on error NotFound: envelopeId != null
      on error Forbidden: envelopeId != null
      on error Conflict: envelopeId != null
    }

    auth op activate(envelopeId: string) -> Envelope {
      route: "POST /v1/envelopes/:envelopeId/activate"
      status: 200
      errors: NotFound, Forbidden, Invalid, Conflict
      post: result.state == "active"
      on error NotFound: envelopeId != null
      on error Forbidden: envelopeId != null
      on error Invalid: envelopeId != null
      on error Conflict: envelopeId != null
    }

    // The signer has no Keycloak account here: the one-time token in the path
    // is the capability. The token is minted when the signer is added.
    public op invitation(token: string) -> Invitation {
      route: "GET /v1/invitations/:token"
      status: 200
      errors: NotFound, Conflict
      post: result.envelopeId != null
      on error NotFound: token != null
      on error Conflict: token != null
    }

    public op sign(token: string, signature: string) -> Signer {
      route: "POST /v1/invitations/:token/sign"
      status: 200
      errors: Invalid, NotFound, Conflict
      post: result.state == "signed"
      on error Invalid: signature != null
      on error NotFound: token != null
      on error Conflict: token != null
    }

    public op decline(token: string, reason: string) -> Envelope {
      route: "POST /v1/invitations/:token/decline"
      status: 200
      errors: Invalid, NotFound, Conflict
      post: result.state == "declined"
      on error Invalid: reason != null
      on error NotFound: token != null
      on error Conflict: token != null
    }

    auth op envelope(envelopeId: string) -> EnvelopeDetail {
      route: "GET /v1/envelopes/:envelopeId"
      status: 200
      errors: NotFound, Forbidden
      post: result.envelope.id != null
      on error NotFound: envelopeId != null
      on error Forbidden: envelopeId != null
    }

    auth op certificate(envelopeId: string) -> bytes {
      route: "GET /v1/envelopes/:envelopeId/certificate"
      status: 200
      errors: NotFound, Forbidden, Unavailable
      file: "text/plain; charset=utf-8", "certificate.txt"
      post: result != null
      on error NotFound: envelopeId != null
      on error Forbidden: envelopeId != null
      on error Unavailable: envelopeId != null
    }

    // A reminder is scheduled, not polled: activate publishes it to the broker
    // with a delay, and the job decides whether the signer still needs it.
    job remind(envelopeId: string, signerId: string, position: int) {
      on: events.reminders
      retry: 2
      effects: store.fetch, mail.send, events.publish
      errors: none
    }

    // The Go guard answers whether the signature record survived its checks.
    // The edge only seals an envelope when every signer is signed.
    job seal(envelopeId: string, signerId: string, position: int, ok: bool, flags: string) {
      on: events.guarded
      retry: 3
      effects: store.fetch, store.find, store.update, files.putBytes, mail.send, events.publish
      errors: none
    }
  }
}

service Guard : http {
  language: go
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

    public op stats(envelopeId: string) -> GuardStats {
      route: "GET /v1/stats/:envelopeId"
      status: 200
      errors: none
      post: result.envelopeId != null
    }

    job guard(envelopeId: string, signerId: string, position: int, name: string, email: string, signatureText: string, signedAt: string, documentSha: string, signatureHash: string, checksum: string, canonical: string, signerCount: int) {
      on: events.guard
      retry: 3
      effects: counters.get, counters.set, counters.counter, events.publish
      errors: none
    }
  }
}

// The auditor owns the hash chain. It is a consumer, not an HTTP side effect:
// a signature that never reaches it leaves a visible gap in the seq.
service Auditor : http {
  language: python
  uses journal: kv
  uses events: queue

  effects {
    allow journal.get, journal.set, journal.scan
  }

  contract {
    public op ping() -> { ok: bool } {
      route: "GET /v1/ping"
      status: 200
      errors: none
      post: result.ok
    }

    public op audit(envelopeId: string) -> AuditView {
      route: "GET /v1/audit/:envelopeId"
      status: 200
      errors: none
      post: result.valid != null
    }

    job record(entryId: string, envelopeId: string, action: string, actor: string, detail: string) {
      on: events.audit
      retry: 3
      effects: journal.get, journal.set, journal.scan
      errors: none
    }
  }
}

environment dev {
  bind store -> postgres(host: "db", port: 5432)
  bind events -> redis(host: "queue", port: 6379)
  bind counters -> redis(host: "queue", port: 6379)
  bind journal -> redis(host: "queue", port: 6379)
  bind files -> s3(host: "s3", port: 9000)
  bind mail -> mailpit
  bind auth -> keycloak(host: "idp", import: "realm.json")
  bind uuid -> local
  deploy docker
}

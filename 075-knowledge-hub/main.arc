module knowledge_hub @0.1.0 {
  meta {
    owner: "@genry"
    status: draft
    since: "2026-12-04"
  }
}

use capability arcod.std.sql @1
use capability arcod.std.kv @1
use capability arcod.std.queue @1
use capability arcod.std.blob @1
use capability arcod.std.llm @1
use capability arcod.std.mail @1
use capability arcod.std.hash @1
use capability arcod.std.ids @1

// Knowledge Hub: a small semantic knowledge base. Documents land in S3,
// Python splits them into overlapping chunks, Node embeds every chunk through
// an OpenAI-compatible model and stores the vectors in Postgres, Go scans the
// chunks for secrets before they are trusted, and search ranks chunks by
// cosine similarity. Ask grounds a model answer in the retrieved chunks and
// returns the citations it used.
//
//   Hub (Node)      the public door and the only SQL writer: spaces, documents,
//                   chunk rows, search log, grounded answers and the two
//                   consumers that embed chunks and finalize the scan verdict.
//   Chunker (Python) a consumer on doc.stored: reads the object from S3,
//                   splits it into overlapping windows and publishes two
//                   pointers (index + scan).
//   Guard (Go)      a consumer on doc.scan: reads the chunk file from S3,
//                   looks for private keys, access keys and card numbers, and
//                   publishes a verdict plus a report object.
//
// Five external systems: PostgreSQL, Redis (queue + kv), MinIO/S3, an
// OpenAI-compatible model and Mailpit. Three languages, three consumers.

type DocumentInput = {
  title: string,
  text: string,
  sourceUrl: string = ""
}

type Space = {
  id: string,
  name: string,
  apiKey: string,
  ownerEmail: email,
  documentCount: int,
  chunkCount: int,
  queryCount: int,
  flaggedCount: int,
  createdAt: datetime
}

type Document = {
  id: string,
  spaceId: string,
  title: string,
  sourceUrl: string,
  blobKey: string,
  sha256: string,
  bytes: int,
  chunkCount: int,
  phase: string,
  scanPhase: string,
  scanRisk: int,
  scanFindings: string,
  scanKey: string,
  createdAt: datetime,
  indexedAt: datetime?
}

// One embedding row. The vector lives beside the text so a search is one
// bounded scan of a space, not a second object-store round trip.
type Chunk = {
  id: string,
  documentId: string,
  spaceId: string,
  title: string,
  ordinal: int,
  text: string,
  words: int,
  vector: list<float>,
  createdAt: datetime
}

type SearchLog = {
  id: string,
  spaceId: string,
  term: string,
  hits: int,
  topScore: number,
  tookMs: int,
  createdAt: datetime
}

type Hit = {
  documentId: string,
  title: string,
  ordinal: int,
  text: string,
  score: number
}

type SearchResult = {
  term: string,
  hits: list<Hit>,
  scanned: int,
  tookMs: int
}

type AskResult = {
  answer: string,
  citations: list<Hit>,
  promptTokens: int,
  completionTokens: int,
  tookMs: int
}

type SpaceAck = {
  id: string,
  name: string,
  apiKey: string,
  ownerEmail: email
}

type DocumentAck = {
  id: string,
  phase: string,
  blobKey: string,
  sha256: string
}

type SpaceStats = {
  spaceId: string,
  documents: int,
  indexed: int,
  chunks: int,
  queries: int,
  flagged: int
}

error Invalid
error NotFound
error Conflict
error Unavailable

service Hub : http {
  uses store: sql
  uses cache: kv(ttl: 3600s)
  uses events: queue
  uses files: blob
  uses model: llm
  uses mail: mail
  uses signer: hash
  uses uuid: ids

  effects {
    allow store.insert, store.fetch, store.find, store.update, store.count,
          store.remove,
          cache.get, cache.set, cache.has,
          events.publish,
          files.put, files.get,
          model.embed, model.chat,
          mail.send, signer.digest, uuid.new
    deny net, fs, exec
  }

  rules {
    unique Space.apiKey
    index Document.spaceId
    index Chunk.spaceId
    index Chunk.documentId
    index SearchLog.spaceId
  }

  contract {
    // A space is created over HTTP in this demo; production puts the same
    // operation behind the identity provider.
    public op createSpace(name: string, ownerEmail: email) -> SpaceAck {
      route: "POST /v1/spaces"
      status: 201
      effects: store.insert, mail.send, uuid.new
      errors: Invalid, Conflict
      post: result.apiKey != null
      on error Invalid: name != null
      on error Conflict: name != null
    }

    // The body goes to S3 and the queue carries only the pointer. The document
    // row starts in phase stored; the Python chunker owns the next step.
    public op uploadDocument(apiKey: string, title: string, text: string, sourceUrl: string = "") -> DocumentAck {
      route: "POST /v1/documents"
      status: 202
      effects: store.find, store.insert, store.update, files.put, events.publish,
               signer.digest, uuid.new
      errors: Invalid, NotFound, Unavailable
      post: result.id != null
      on error Invalid: apiKey != null
      on error NotFound: apiKey != null
      on error Unavailable: apiKey != null
    }

    public op document(documentId: string) -> Document {
      route: "GET /v1/documents/:documentId"
      status: 200
      effects: store.fetch
      errors: NotFound
      post: result.id != null
      on error NotFound: documentId != null
    }

    public op documents(spaceId: string) -> list<Document> {
      route: "GET /v1/spaces/:spaceId/documents"
      status: 200
      effects: store.find
      errors: NotFound
      post: result != null
      on error NotFound: spaceId != null
    }

    // Query text is embedded with the same model as the chunks. Ranking is an
    // exact cosine over the rows of one space: the example is deliberately a
    // scan, not an ANN index, and the response says how many rows it touched.
    public op search(apiKey: string, query: string, topK: int = 5) -> SearchResult {
      route: "POST /v1/search"
      status: 200
      effects: store.find, store.insert, model.embed, uuid.new
      errors: Invalid, NotFound, Unavailable
      post: result.term != null
      on error Invalid: apiKey != null
      on error NotFound: apiKey != null
      on error Unavailable: apiKey != null
    }

    // Retrieval-augmented answer: the same hits are passed to the model as
    // numbered sources, and the response returns the citations the answer was
    // grounded in. No hit means no invented answer.
    public op ask(apiKey: string, question: string, topK: int = 3) -> AskResult {
      route: "POST /v1/ask"
      status: 200
      effects: store.find, store.insert, model.embed, model.chat, uuid.new
      errors: Invalid, NotFound, Unavailable
      post: result.answer != null
      on error Invalid: apiKey != null
      on error NotFound: apiKey != null
      on error Unavailable: apiKey != null
    }

    public op spaceStats(spaceId: string) -> SpaceStats {
      route: "GET /v1/spaces/:spaceId/stats"
      status: 200
      effects: store.fetch, store.count
      errors: NotFound
      post: result.spaceId != null
      on error NotFound: spaceId != null
    }

    // Python wrote chunks/<documentId>.json and published the pointer. This
    // job embeds the whole batch in one model call and inserts one row per
    // chunk. A retry rewrites the same deterministic ids.
    job indexChunks(documentId: string, spaceId: string, chunkKey: string, count: int, sha256: string, at: string) {
      on: events.doc_chunked
      retry: 3
      effects: store.fetch, store.insert, store.update, store.count, files.get,
               model.embed, uuid.new
      errors: none
    }

    // Go's verdict is already in the report object; the row records it, and a
    // flagged document notifies the space owner.
    job finalizeScan(documentId: string, spaceId: string, verdict: string, risk: int, findings: string, reportKey: string, at: string) {
      on: events.doc_scanned
      retry: 3
      effects: store.fetch, store.update, mail.send
      errors: none
    }
  }
}

// Splits the stored text into overlapping word windows. No SQL and no model:
// the chunk file is the hand-off, and the two pointers let Node index while Go
// scans without either reading the other's rows.
service Chunker : http {
  language: python
  uses files: blob
  uses events: queue
  uses signer: hash

  effects {
    allow files.get, files.put, events.publish, signer.digest
  }

  contract {
    public op ping() -> { ok: bool } {
      route: "GET /v1/ping"
      status: 200
      errors: none
      post: result.ok
    }

    job chunk(documentId: string, spaceId: string, blobKey: string, title: string, at: string) {
      on: events.doc_stored
      retry: 3
      effects: files.get, files.put, events.publish, signer.digest
      errors: none
    }
  }
}

// A content guard, not an embedding worker: the Go runtime has no model
// capability, so it reads the chunk file from S3 and publishes a verdict.
service Guard : http {
  language: go
  uses files: blob
  uses events: queue

  effects {
    allow files.getBytes, files.put, events.publish
  }

  contract {
    public op ping() -> { ok: bool } {
      route: "GET /v1/ping"
      status: 200
      errors: none
      post: result.ok
    }

    job scan(documentId: string, spaceId: string, chunkKey: string, count: int, at: string) {
      on: events.doc_scan
      retry: 3
      effects: files.getBytes, files.put, events.publish
      errors: none
    }
  }
}

environment dev {
  bind store -> postgres(host: "db", port: 5432)
  bind cache -> redis(host: "queue", port: 6379)
  bind events -> redis(host: "queue", port: 6379)
  bind files -> s3(host: "s3", port: 9000)
  // Any OpenAI-compatible endpoint speaks this wire. The smoke runs a
  // deterministic host mock on :9099; the width is declared once here.
  bind model -> openai(baseUrl: "http://host.docker.internal:9099/v1", model: "arcod-mock", dim: 16)
  bind mail -> mailpit
  bind signer -> local
  bind uuid -> local
  deploy docker
}

module catalog_hub @0.1.0 {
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
use capability arcod.std.mail @1
use capability arcod.std.identity @1
use capability arcod.std.ids @1
use capability arcod.std.hash @1

// Catalog Hub: a multi-vendor product catalog with variants/SKU, media, a
// cached storefront, supplier stock sync and a price-margin audit.
//
//   Api (Node)     the public door and the only SQL writer: products,
//                  variants, media rows, audit rows, storefront cache and
//                  view counters. It talks to the supplier ERP.
//   Media (Go)     a consumer on media_uploaded: reads the uploaded bytes from
//                  S3, checks the magic bytes, hashes the object and writes a
//                  derivative manifest. It owns no table.
//   Audit (Python) a consumer on product_published: reads the catalog snapshot
//                  from S3, computes the margin, writes an audit report and
//                  publishes audit_ready. It owns no table.
//
// Six external systems: PostgreSQL, Redis (kv + queue), MinIO/S3, Keycloak,
// Mailpit and the supplier ERP mock. Three languages, three consumers.

type VariantInput = {
  sku: string,
  title: string,
  priceCents: int,
  costCents: int,
  stock: int
}

type Product = {
  id: string,
  vendorId: string,
  vendorEmail: email,
  slug: string,
  title: string,
  description: string,
  currency: string,
  phase: string,
  variantCount: int,
  mediaCount: int,
  lowStockCount: int,
  auditKey: string,
  auditFlagged: bool,
  createdAt: datetime,
  updatedAt: datetime,
  publishedAt: datetime?
}

type Variant = {
  id: string,
  productId: string,
  sku: string,
  title: string,
  priceCents: int,
  costCents: int,
  stock: int,
  currency: string,
  createdAt: datetime
}

type Media = {
  id: string,
  productId: string,
  name: string,
  contentType: string,
  size: int,
  blobKey: string,
  sha256: string,
  width: int,
  height: int,
  phase: string,
  createdAt: datetime
}

type Audit = {
  id: string,
  productId: string,
  marginBps: int,
  flagged: bool,
  reportKey: string,
  createdAt: datetime
}

type StorefrontVariant = {
  sku: string,
  title: string,
  priceCents: int,
  stock: int
}

type Storefront = {
  productId: string,
  slug: string,
  title: string,
  currency: string,
  variants: list<StorefrontVariant>,
  cached: bool
}

type MediaAck = {
  id: string,
  phase: string,
  queued: bool
}

type PublishAck = {
  productId: string,
  phase: string,
  auditQueued: bool
}

type StockSync = {
  productId: string,
  updated: int,
  lowStock: int,
  erpSeenAt: datetime
}

type ViewCount = {
  productId: string,
  views: int
}

type AuditReport = {
  id: string,
  productId: string,
  marginBps: int,
  flagged: bool,
  reportKey: string,
  createdAt: datetime
}

type CatalogStats = {
  products: int,
  published: int,
  variants: int,
  media: int,
  audited: int,
  flagged: int
}

type ErpStock = {
  sku: string,
  stock: int,
  costCents: int
}

error Unauthorized
error Invalid
error NotFound
error Forbidden
error Conflict
error Unavailable
error SkuTaken status 409

// The supplier's ERP. The host mock answers stock and cost for one SKU.
external service ErpApi : http {
  contract {
    op stock(sku: string) -> ErpStock {
      route: "POST /erp/stock"
    }
  }
}

service Api : http {
  uses store: sql(ttl: 31536000s)
  uses events: queue
  uses files: blob
  uses mail: mail
  uses auth: identity
  uses uuid: ids
  uses cache: kv(ttl: 300s)

  roles: vendor, admin

  effects {
    allow store.insert, store.fetch, store.find, store.update, store.count,
          events.publish,
          files.put, files.putBytes,
          mail.send,
          auth.actor, uuid.new,
          cache.get, cache.set, cache.counter, cache.del,
          ErpApi.stock
    deny net, fs, exec
  }

  rules {
    unique Product.slug
    unique Variant.sku
    index Variant.productId
    index Media.productId
    index Audit.productId
  }

  contract {
    public op ping() -> { ok: bool } {
      route: "GET /v1/ping"
      status: 200
      errors: none
      post: result.ok
    }

    // Product and its first variants are one fact: a duplicate SKU anywhere in
    // the list rolls the whole product back (transactional, SkuTaken).
    auth transactional op createProduct(title: string, slug: string, description: string, currency: string, variants: list<VariantInput>) -> Product {
      route: "POST /v1/products"
      roles: vendor, admin
      status: 201
      effects: store.insert, auth.actor, uuid.new
      errors: Unauthorized, Invalid, Forbidden, Conflict, SkuTaken
      post: result.id != null
      on error Unauthorized: slug != null
      on error Invalid: slug != null
      on error Forbidden: slug != null
      on error Conflict: slug != null
      on error SkuTaken: slug != null
    }

    auth transactional op addVariant(productId: string, sku: string, title: string, priceCents: int, costCents: int, stock: int) -> Variant {
      route: "POST /v1/products/:productId/variants"
      roles: vendor, admin
      status: 201
      effects: store.fetch, store.find, store.insert, store.update
      errors: Unauthorized, Invalid, NotFound, Forbidden, SkuTaken
      post: result.id != null
      on error Unauthorized: sku != null
      on error Invalid: sku != null
      on error NotFound: productId != null
      on error Forbidden: productId != null
      on error SkuTaken: sku != null
    }

    // Publishing writes the snapshot to S3 and hands the id to Python. The
    // storefront reads it from an ordinary SQL row, not from the snapshot.
    auth op publish(productId: string) -> PublishAck {
      route: "POST /v1/products/:productId/publish"
      roles: vendor, admin
      status: 202
      effects: store.fetch, store.find, store.update, files.put, events.publish, cache.del
      errors: Unauthorized, Invalid, NotFound, Forbidden, Conflict
      post: result.auditQueued
      on error Unauthorized: productId != null
      on error NotFound: productId != null
      on error Forbidden: productId != null
      on error Conflict: productId != null
    }

    // The browser sends base64; the body decodes it and writes bytes, so the
    // object is the image itself, not a JSON wrapper.
    auth op uploadMedia(productId: string, name: string, contentType: string, contentBase64: string) -> MediaAck {
      route: "POST /v1/products/:productId/media"
      roles: vendor, admin
      status: 201
      effects: store.fetch, store.insert, store.update, files.putBytes, events.publish, uuid.new
      errors: Unauthorized, Invalid, NotFound, Forbidden, Unavailable
      post: result.queued
      on error Unauthorized: productId != null
      on error Invalid: name != null
      on error NotFound: productId != null
      on error Forbidden: productId != null
      on error Unavailable: productId != null
    }

    // Ask the supplier for live stock and cost, then persist each variant.
    auth op syncStock(productId: string) -> StockSync {
      route: "POST /v1/products/:productId/stock"
      roles: vendor, admin
      status: 200
      effects: store.fetch, store.find, store.update, mail.send, cache.del, ErpApi.stock
      errors: Unauthorized, NotFound, Forbidden, Unavailable
      post: result.productId != null
      on error Unauthorized: productId != null
      on error NotFound: productId != null
      on error Forbidden: productId != null
      on error Unavailable: productId != null
    }

    public op storefront(slug: string) -> Storefront {
      route: "GET /v1/storefront/:slug"
      status: 200
      effects: store.find, cache.get, cache.set
      errors: NotFound
      post: result.slug != null
      on error NotFound: slug != null
    }

    public op productView(productId: string) -> ViewCount {
      route: "POST /v1/products/:productId/view"
      status: 200
      effects: store.fetch, cache.counter
      errors: NotFound
      post: result.views != null
      on error NotFound: productId != null
    }

    public op media(productId: string) -> list<Media> {
      route: "GET /v1/products/:productId/media"
      status: 200
      effects: store.find
      errors: none
      post: result != null
    }

    public op auditReport(productId: string) -> AuditReport {
      route: "GET /v1/audit/:productId"
      status: 200
      effects: store.find
      errors: NotFound
      post: result.id != null
      on error NotFound: productId != null
    }

    public op stats() -> CatalogStats {
      route: "GET /v1/stats"
      status: 200
      effects: store.count
      errors: none
      post: result.products != null
    }

    job finalizeMedia(mediaId: string, productId: string, key: string, hash: string, width: int, height: int, bytes: int, accepted: bool, reason: string) {
      on: events.media_ready
      retry: 3
      effects: store.fetch, store.update
      errors: none
    }

    job finalizeAudit(productId: string, auditKey: string, marginBps: int, flagged: bool, at: string) {
      on: events.audit_ready
      retry: 3
      effects: store.fetch, store.insert, store.update, mail.send, uuid.new
      errors: none
    }
  }
}

// Image validation and manifest writing. No SQL: the object store and the
// queue are the whole interface.
service MediaWorker : http {
  language: go
  uses files: blob
  uses events: queue
  uses signer: hash

  effects {
    allow files.get, files.getBytes, files.put, events.publish, signer.digest
  }

  contract {
    public op ping() -> { ok: bool } {
      route: "GET /v1/ping"
      status: 200
      errors: none
      post: result.ok
    }

    job scan(mediaId: string, productId: string, key: string, contentType: string, name: string) {
      on: events.media_uploaded
      retry: 3
      effects: files.getBytes, files.put, events.publish, signer.digest
      errors: none
    }
  }
}

// The price desk. It reads the published snapshot from S3 and leaves a report
// there; its only state is the Redis counter and the last margin.
service PriceAudit : http {
  language: python
  uses files: blob
  uses events: queue
  uses counters: kv

  effects {
    allow files.get, files.put, events.publish,
          counters.counter, counters.get, counters.set
  }

  contract {
    public op ping() -> { ok: bool } {
      route: "GET /v1/ping"
      status: 200
      errors: none
      post: result.ok
    }

    job audit(productId: string, key: string, vendorEmail: email, slug: string, at: string) {
      on: events.product_published
      retry: 3
      effects: files.get, files.put, events.publish,
               counters.counter, counters.get, counters.set
      errors: none
    }
  }
}

environment dev {
  bind store -> postgres(host: "db", port: 5432)
  bind cache -> redis(host: "queue", port: 6379)
  bind events -> redis(host: "queue", port: 6379)
  bind counters -> redis(host: "queue", port: 6379)
  bind files -> s3(host: "s3", port: 9000)
  bind mail -> mailpit
  bind auth -> keycloak(host: "idp", import: "realm.json")
  bind uuid -> local
  bind signer -> local
  bind ErpApi -> endpoint(url: "http://localhost:8094")
  deploy docker
}

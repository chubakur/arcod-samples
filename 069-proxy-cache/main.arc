module proxy_cache @0.1.0 {
  meta {
    owner: "@genry"
    status: "draft"
    since: "2026-12-02"
  }
}

use capability arcod.std.kv @1
use capability arcod.std.queue @1
use capability arcod.std.olap @1
use capability arcod.std.endpoint @1
use capability arcod.std.ids @1

// Proxy cache for one upstream API.
//
// The service owns the cache policy, not the upstream: a quote is served
// fresh for FRESH seconds, then served stale for STALE seconds while a job
// refreshes it, and only a cold key waits for the upstream in the request.
// "publishLater" is the delayed-refresh door: a prefetch asks the queue for a
// refresh after N seconds without a timer in the service.
//
// This is not a generic HTTP proxy: an operation cannot read the incoming
// path or headers yet (chubakur/arcod#99), so the upstream surface is the
// three routes below. The sample shows what a cache can do today; the gateway
// idea (016) waits for #99.

type CachedQuote = {
  symbol: string,
  price: int,
  currency: string,
  asOf: datetime,
  fetchedAt: int
}

type QuoteView = {
  symbol: string,
  price: int,
  currency: string,
  asOf: datetime,
  cache: string,
  ageSeconds: int
}

type CacheEvent = {
  id: string,
  symbol: string,
  outcome: string,
  ageSeconds: int,
  latencyMs: int,
  at: datetime
}

type CacheStat = {
  outcome: string,
  events: int
}

type PrefetchReply = {
  symbol: string,
  afterSeconds: int,
  scheduled: bool
}

error Invalid
error Unavailable

service Gateway : http {
  uses cache: kv(ttl: 3600s)
  uses jobs: queue
  uses metrics: olap(orderBy: "at", ttl: 30d)
  uses upstream: endpoint
  uses uuid: ids

  effects {
    allow cache.get, cache.set,
          jobs.publish, jobs.publishLater,
          metrics.append, metrics.select,
          upstream.call, uuid.new
  }

  contract {
    public op ping() -> { ok: bool } {
      route: "GET /v1/ping"
      status: 200
      errors: none
      post: result.ok
    }

    // Fresh -> hit; stale -> return the old quote and publish a refresh; cold
    // -> call the upstream inside the request.
    public op quote(symbol: string) -> QuoteView {
      route: "GET /v1/quotes/:symbol"
      status: 200
      effects: cache.get, cache.set, jobs.publish, metrics.append, upstream.call, uuid.new
      errors: Invalid, Unavailable
      post: result.symbol != null
      on error Invalid: symbol != null
      on error Unavailable: symbol != null
    }

    // The delayed door: the queue holds the message until the delay passes.
    public op prefetch(symbol: string, afterSeconds: int = 2) -> PrefetchReply {
      route: "POST /v1/prefetch/:symbol"
      status: 202
      effects: jobs.publishLater
      errors: Invalid
      post: result.symbol != null
      on error Invalid: symbol != null
    }

    public op stats() -> list<CacheStat> {
      route: "GET /v1/stats"
      status: 200
      effects: metrics.select
      errors: none
      post: result != null
    }

    // One refresh per stale hit or delayed prefetch. A failure throws, so the
    // queue retries and then dead-letters; the old entry stays readable.
    job refresh(symbol: string) {
      on: jobs.quote_refresh
      retry: 2
      effects: upstream.call, cache.set, metrics.append, uuid.new
      errors: none
    }
  }
}

environment dev {
  bind cache -> redis(host: "queue", port: 6379)
  bind jobs -> redis(host: "queue", port: 6379)
  bind metrics -> clickhouse
  bind upstream -> endpoint(url: "http://host.docker.internal:8096")
  bind uuid -> local
  deploy docker
}

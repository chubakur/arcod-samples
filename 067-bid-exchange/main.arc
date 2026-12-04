module bid_exchange @0.1.0 {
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
use capability arcod.std.olap @1
use capability arcod.std.mail @1
use capability arcod.std.identity @1
use capability arcod.std.ids @1

// Bid Exchange: a real-time ad exchange. A supply-side caller asks for a bid
// on one placement; the exchange auctions it among its own campaigns and three
// external demand-side platforms, charges the second price and keeps a pacing
// ledger in Redis.
//
//   Exchange (Node)  the door and the only OLAP/creative owner: campaigns,
//                    creatives in S3, the auction itself, click tracking,
//                    per-campaign statistics, the daily close.
//   Pacer (Go)       a consumer on bid.won: increments the Redis pacing
//                    counters and publishes budget_exhausted when a campaign
//                    has spent its day. No SQL, no S3.
//   Billing (Python) a consumer on day.close: aggregates the day's won
//                    auctions in SQL, writes invoices and their lines, puts the
//                    CSV in S3 and publishes invoice.issued.
//
// Six external systems: PostgreSQL, Redis (kv + queue), ClickHouse,
// MinIO/S3, Keycloak, Mailpit — plus three DSP endpoints behind one mock.
// Three languages, two consumers, one auction.

type CampaignInput = {
  name: string,
  country: string,
  category: string,
  bidCents: int,
  dailyBudgetCents: int,
  creativeHtml: string
}

type Campaign = {
  id: string,
  advertiserId: string,
  advertiserEmail: email,
  name: string,
  country: string,
  category: string,
  bidCents: int,
  dailyBudgetCents: int,
  spentCents: int,
  impressions: int,
  clicks: int,
  state: string,
  creativeKey: string,
  createdAt: datetime,
  pausedAt: datetime?
}

type BidRequest = {
  placement: string,
  country: string,
  userId: string,
  floorCents: int,
  category: string
}

type BidResponse = {
  bidder: string,
  bidCents: int,
  markup: string
}

type AuctionResult = {
  auctionId: string,
  campaignId: string,
  bidder: string,
  priceCents: int,
  creative: string
}

type ClickAck = {
  auctionId: string,
  clicked: bool
}

type Auction = {
  id: string,
  campaignId: string,
  campaignName: string,
  advertiserId: string,
  advertiserEmail: email,
  bidder: string,
  country: string,
  userId: string,
  floorCents: int,
  priceCents: int,
  clicked: bool,
  day: string,
  createdAt: datetime
}

type Delivery = {
  id: string,
  auctionId: string,
  campaignId: string,
  advertiserId: string,
  bidder: string,
  country: string,
  userId: string,
  kind: string,
  priceCents: int,
  occurredAt: datetime
}

type Invoice = {
  id: string,
  advertiserId: string,
  advertiserEmail: email,
  day: string,
  state: string,
  impressions: int,
  clicks: int,
  totalCents: int,
  csvKey: string,
  createdAt: datetime,
  deliveredAt: datetime?
}

type InvoiceLine = {
  id: string,
  invoiceId: string,
  campaignId: string,
  campaignName: string,
  impressions: int,
  clicks: int,
  totalCents: int
}

type InvoiceView = {
  invoice: Invoice,
  lines: list<InvoiceLine>
}

type CampaignStats = {
  campaignId: string,
  impressions: int,
  clicks: int,
  spendCents: int,
  users: int,
  ctr: number
}

type CloseAck = {
  day: string,
  queued: bool
}

type InvoiceLineInput = {
  campaignId: string,
  campaignName: string,
  impressions: int,
  clicks: int,
  totalCents: int
}

error Unauthorized
error Invalid
error NotFound
error Forbidden
error Conflict

// The three demand-side platforms. Each one describes only the call we make;
// the host mock answers all three on different paths.
external service DspNorth : http {
  contract {
    op bid(request: BidRequest) -> BidResponse {
      route: "POST /v1/bid"
    }
  }
}

external service DspSouth : http {
  contract {
    op bid(request: BidRequest) -> BidResponse {
      route: "POST /v1/bid"
    }
  }
}

external service DspHouse : http {
  contract {
    op bid(request: BidRequest) -> BidResponse {
      route: "POST /v1/bid"
    }
  }
}

service Exchange : http {
  uses store: sql(ttl: 31536000s)
  uses cache: kv(ttl: 86400s)
  uses events: queue
  uses files: blob
  uses analytics: olap(orderBy: "occurredAt", ttl: 90d)
  uses mail: mail
  uses auth: identity
  uses uuid: ids

  roles: advertiser, admin

  effects {
    allow store.insert, store.fetch, store.find, store.update, store.updateWhere,
          cache.get, cache.set, cache.has,
          events.publish,
          files.put, files.get,
          analytics.append, analytics.select,
          mail.send,
          auth.actor, uuid.new,
          DspNorth.bid, DspSouth.bid, DspHouse.bid
    deny net, fs, exec
  }

  rules {
    index Campaign.advertiserId
    index Auction.campaignId
    index Auction.day
    unique Invoice.(advertiserId, day)
    index InvoiceLine.invoiceId
  }

  contract {
    public op ping() -> { ok: bool } {
      route: "GET /v1/ping"
      status: 200
      errors: none
      post: result.ok
    }

    // The creative lives in S3, the row points at it. The advertiser comes
    // from the token, never from the body.
    auth op createCampaign(name: string, country: string, category: string, bidCents: int, dailyBudgetCents: int, creativeHtml: string) -> Campaign {
      route: "POST /v1/campaigns"
      roles: advertiser, admin
      status: 201
      effects: store.insert, auth.actor, uuid.new, files.put
      errors: Unauthorized, Invalid
      post: result.id != null
      on error Unauthorized: name != null
      on error Invalid: name != null
    }

    // A bid request. Public by design: the supply side has no Keycloak
    // account here. The exchange's own campaigns and the three DSPs bid; the
    // highest wins, the second price is charged.
    public op auction(placement: string, country: string, userId: string, floorCents: int, category: string) -> AuctionResult {
      route: "POST /v1/auctions"
      status: 200
      effects: store.find, store.fetch, store.insert, store.update,
               cache.has, cache.set,
               files.get, analytics.append, events.publish, uuid.new,
               DspNorth.bid, DspSouth.bid, DspHouse.bid
      errors: Invalid
      post: result.auctionId != null
      on error Invalid: floorCents >= 0
    }

    // One billable click per auction: the conditional update on clicked is the
    // guard, so a retried beacon is not a second click.
    public op click(auctionId: string) -> ClickAck {
      route: "POST /v1/clicks/:auctionId"
      status: 200
      effects: store.fetch, store.update, store.updateWhere, analytics.append
      errors: Invalid, NotFound
      post: result.auctionId != null
      on error Invalid: auctionId != null
      on error NotFound: auctionId != null
    }

    auth op campaigns() -> list<Campaign> {
      route: "GET /v1/campaigns"
      roles: advertiser, admin
      status: 200
      effects: store.find, auth.actor
      errors: Unauthorized
      post: result != null
      on error Unauthorized: result != null
    }

    // ClickHouse holds the deliveries; SQL holds the budget. The answer is
    // both, and the CTR is computed from the two counts.
    auth op campaignStats(campaignId: string) -> CampaignStats {
      route: "GET /v1/campaigns/:campaignId/stats"
      roles: advertiser, admin
      status: 200
      effects: store.fetch, auth.actor, analytics.select
      errors: Unauthorized, NotFound, Forbidden
      post: result.campaignId != null
      on error Unauthorized: campaignId != null
      on error NotFound: campaignId != null
      on error Forbidden: campaignId != null
    }

    // The close is a job: the request writes the day's won auctions to S3 and
    // publishes the pointer. Python does the grouping; the rows come back to
    // Node, which is the only SQL migration owner in this build.
    auth op closeDay(day: string) -> CloseAck {
      route: "POST /v1/billing/days"
      roles: admin
      status: 202
      effects: store.find, files.put, events.publish, auth.actor
      errors: Unauthorized, Invalid, Conflict
      post: result.queued
      on error Unauthorized: day != null
      on error Invalid: day != null
      on error Conflict: day != null
    }

    auth op invoices() -> list<Invoice> {
      route: "GET /v1/invoices"
      roles: advertiser, admin
      status: 200
      effects: store.find, auth.actor
      errors: Unauthorized
      post: result != null
      on error Unauthorized: result != null
    }

    auth op invoice(invoiceId: string) -> InvoiceView {
      route: "GET /v1/invoices/:invoiceId"
      roles: advertiser, admin
      status: 200
      effects: store.fetch, store.find, auth.actor
      errors: Unauthorized, NotFound, Forbidden
      post: result.invoice.id != null
      on error Unauthorized: invoiceId != null
      on error NotFound: invoiceId != null
      on error Forbidden: invoiceId != null
    }

    // The pacing loop closes here: Go counted the spend and said the budget is
    // gone, Node pauses the campaign so the next auction skips it.
    job pauseCampaign(campaignId: string, advertiserId: string, spentCents: int, dailyBudgetCents: int) {
      on: events.budget_exhausted
      retry: 3
      effects: store.fetch, store.update, mail.send
      errors: none
    }

    // Python counted the day and left the numbers in the message. The insert
    // is guarded by the (advertiserId, day) lookup, so a redelivery is not a
    // second invoice.
    job persistInvoice(invoiceId: string, advertiserId: string, advertiserEmail: email, day: string, impressions: int, clicks: int, totalCents: int, csvKey: string, lines: list<InvoiceLineInput>) {
      on: events.invoice_computed
      retry: 3
      effects: store.find, store.insert, events.publish
      errors: none
    }

    job deliverInvoice(invoiceId: string) {
      on: events.invoice_issued
      retry: 3
      effects: store.fetch, store.update, mail.send
      errors: none
    }
  }
}

// The pacing ledger. Every won auction bumps two raw Redis counters; the
// budget check happens against the counter, not against SQL. It owns no table
// and no object.
service Pacer : http {
  language: go
  uses ledger: kv
  uses events: queue

  effects {
    allow ledger.get, ledger.set, ledger.incr, events.publish
  }

  contract {
    public op ping() -> { ok: bool } {
      route: "GET /v1/ping"
      status: 200
      errors: none
      post: result.ok
    }

    job pace(campaignId: string, advertiserId: string, priceCents: int, dailyBudgetCents: int, at: string) {
      on: events.bid_won
      retry: 3
      effects: ledger.get, ledger.set, ledger.incr, events.publish
      errors: none
    }
  }
}

// Invoicing. Python reads the day snapshot from S3, groups the won auctions
// by advertiser and campaign, writes the CSV object and publishes the numbers.
// It owns no table: two SQL services in one database cannot start yet (the
// Python kit emits DTO tables into the shared migration ledger), so Node
// persists the rows it is told.
service Billing : http {
  language: python
  uses events: queue
  uses files: blob
  uses uuid: ids

  effects {
    allow files.get, files.put, events.publish, uuid.new
    deny net, fs, exec
  }

  contract {
    public op ping() -> { ok: bool } {
      route: "GET /v1/ping"
      status: 200
      errors: none
      post: result.ok
    }

    job billDay(day: string, snapshotKey: string) {
      on: events.day_close
      retry: 3
      effects: files.get, files.put, events.publish, uuid.new
      errors: none
    }
  }
}

environment dev {
  bind store -> postgres(host: "db", port: 5432)
  bind cache -> redis(host: "queue", port: 6379)
  bind events -> redis(host: "queue", port: 6379)
  bind ledger -> redis(host: "queue", port: 6379)
  bind files -> s3(host: "s3", port: 9000)
  bind analytics -> clickhouse
  bind mail -> mailpit
  bind auth -> keycloak(host: "idp", import: "realm.json")
  bind uuid -> local
  bind DspNorth -> endpoint(url: "http://localhost:8095/north")
  bind DspSouth -> endpoint(url: "http://localhost:8095/south")
  bind DspHouse -> endpoint(url: "http://localhost:8095/house")
  deploy docker
}

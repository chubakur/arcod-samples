module rtb_antifraud @0.1.0 {
  meta {
    owner: "@genry"
    status: draft
    since: "2026-12-15"
  }
}

use capability arcod.std.sql @1
use capability arcod.std.kv @1
use capability arcod.std.queue @1
use capability arcod.std.blob @1
use capability arcod.std.mail @1
use capability arcod.std.identity @1
use capability arcod.std.olap @1
use capability arcod.std.hash @1
use capability arcod.std.ids @1

// RTB ad exchange with antifraud and clearing. A supply-side caller sends a
// bid request to the Go Bidder; the bidder reads active campaign snapshots and
// today's pacing counters from Redis, filters by placement/country/category
// and remaining budget, runs a Vickrey second-price auction and reserves the
// winning price in the Redis pacing counter. Node Api receives impression and
// click beacons, records a pending Event and publishes ad_event. Python
// Antifraud inspects each event (fast click, suspicious User-Agent, IP farm,
// click burst) using Redis counters and publishes event_verdict. Node
// settleEvent is the single SQL writer: it fences the Event, moves money from
// balanceCents to reservedCents with an atomic overdraft guard, records a
// Charge, settles every third reserved charge, writes valid events to
// ClickHouse and mails on fraud or a budget below 10%. An admin closes the day:
// Node settles the remaining reserved charges, writes a signed act and CSV
// export to S3 and stores the Act row.
//
//   Api (Node)        door and only SQL/OLAP/act writer: advertisers, campaigns,
//                     events, charges, acts; campaign snapshots and bid records
//                     in Redis; creatives, acts and exports in S3; mail.
//   Bidder (Go)       public Vickrey auction over Redis snapshots and pacing
//                     counters; writes rtb:bid:<id> for tracking.
//   Antifraud (Py)    consumer on ad_event: fraud rules in Redis, publishes
//                     event_verdict.
//
// External systems: PostgreSQL, Redis (kv + queue), ClickHouse, MinIO/S3,
// Keycloak, Mailpit. Six. Three languages, two consumers.

error Unauthorized status 401
error Forbidden status 403
error NotFound status 404
error Invalid status 400
error Conflict status 409

type Advertiser = {
  id: string,
  name: string,
  email: email,
  balanceCents: int,
  reservedCents: int,
  createdAt: datetime,
  updatedAt: datetime
}

type Campaign = {
  id: string,
  advertiserId: string,
  advertiserEmail: email,
  name: string,
  placement: string,
  country: string,
  category: string,
  bidCents: int,
  dailyBudgetCents: int,
  spentCents: int,
  state: string,
  lowBudgetAlerted: bool,
  creativeKey: string,
  createdAt: datetime,
  updatedAt: datetime
}

type BidResult = {
  auctionId: string,
  campaignId: string,
  priceCents: int,
  floorCents: int,
  placement: string,
  creativeKey: string
}

type TrackAck = {
  eventId: string,
  accepted: bool
}

type Event = {
  id: string,
  auctionId: string,
  campaignId: string,
  advertiserId: string,
  kind: string,
  userId: string,
  ip: string,
  userAgent: string,
  placement: string,
  occurredAt: datetime,
  day: string,
  priceCents: int,
  state: string,
  valid: bool,
  reasons: string,
  amountCents: int,
  chargeState: string,
  createdAt: datetime,
  updatedAt: datetime
}

type Charge = {
  id: string,
  eventId: string,
  auctionId: string,
  campaignId: string,
  advertiserId: string,
  amountCents: int,
  day: string,
  state: string,
  createdAt: datetime,
  settledAt: datetime?
}

type AdMetric = {
  id: string,
  eventId: string,
  auctionId: string,
  campaignId: string,
  advertiserId: string,
  kind: string,
  priceCents: int,
  userId: string,
  placement: string,
  occurredAt: datetime
}

type CampaignStats = {
  campaignId: string,
  impressions: int,
  clicks: int,
  spendCents: int,
  users: int,
  ctr: number,
  ecpm: number
}

type Act = {
  id: string,
  day: string,
  impressions: int,
  clicks: int,
  fraudEvents: int,
  eventCount: int,
  settledCents: int,
  declinedCents: int,
  digest: string,
  signature: string,
  actKey: string,
  csvKey: string,
  createdAt: datetime
}

type CloseAck = {
  day: string,
  actId: string,
  actKey: string,
  csvKey: string,
  signature: string
}

type Board = {
  advertisers: int,
  campaigns: int,
  events: int,
  validEvents: int,
  fraudEvents: int,
  settledCents: int,
  reservedCents: int,
  declinedCents: int,
  metrics: int,
  acts: int
}

service Api : http {
  uses store: sql
  uses cache: kv(ttl: 604800s)
  uses events: queue
  uses files: blob
  uses analytics: olap(orderBy: "occurredAt", ttl: 90d)
  uses mail: mail
  uses auth: identity
  uses signer: hash
  uses uuid: ids

  roles: advertiser, admin

  effects {
    allow store.insert, store.fetch, store.find, store.update, store.updateWhere,
          store.count, store.aggregate,
          cache.get, cache.set,
          events.publish,
          files.put, files.get, files.getBytes,
          analytics.append, analytics.select,
          mail.send,
          auth.actor,
          signer.digest, signer.hmac,
          uuid.new
    deny net, fs, exec
  }

  rules {
    unique Advertiser.email
    unique Charge.eventId
    unique Act.day
    index Campaign.advertiserId
    index Event.auctionId
    index Event.campaignId
    index Event.day
    index Charge.advertiserId
    index Charge.day
  }

  contract {
    public op ping() -> { ok: bool } {
      route: "GET /v1/ping"
      status: 200
      errors: none
      post: result.ok
    }

    // Tracking beacon: an impression or click on a won auction. The auction
    // record comes from Redis (written by Go), the event is pending SQL row and
    // an ad_event message for Python.
    public op track(auctionId: string, kind: string, ip: string,
                    userAgent: string, occurredAt: string) -> TrackAck {
      route: "POST /v1/track"
      status: 200
      effects: cache.get, store.insert, events.publish, uuid.new
      errors: Invalid, NotFound
      post: result.eventId != null
      on error Invalid: auctionId != null
      on error NotFound: auctionId != null
    }

    auth op registerAdvertiser(name: string) -> Advertiser {
      route: "POST /v1/advertisers"
      roles: advertiser
      status: 201
      effects: store.fetch, store.insert, auth.actor
      errors: Unauthorized, Forbidden, Invalid, Conflict
      post: result.id != null
      on error Unauthorized: name != null
      on error Forbidden: name != null
      on error Invalid: name != null
      on error Conflict: name != null
    }

    auth op advertiser() -> Advertiser {
      route: "GET /v1/advertiser"
      roles: advertiser
      status: 200
      effects: store.fetch, auth.actor
      errors: Unauthorized, Forbidden, NotFound
      post: result.id != null
      on error Unauthorized: result != null
      on error Forbidden: result != null
      on error NotFound: result != null
    }

    auth op addFunds(advertiserId: string, amountCents: int) -> Advertiser {
      route: "POST /v1/advertisers/:advertiserId/funds"
      roles: admin
      status: 200
      effects: store.fetch, store.updateWhere, auth.actor
      errors: Unauthorized, Forbidden, NotFound, Invalid
      post: result.id != null
      on error Unauthorized: advertiserId != null
      on error Forbidden: advertiserId != null
      on error NotFound: advertiserId != null
      on error Invalid: advertiserId != null
    }

    // Creates the SQL row, puts the creative in S3 and publishes the campaign
    // snapshot and the index list into Redis for the Go bidder.
    auth op createCampaign(name: string, placement: string, country: string,
                           category: string, bidCents: int,
                           dailyBudgetCents: int, creativeHtml: string) -> Campaign {
      route: "POST /v1/campaigns"
      roles: advertiser
      status: 201
      effects: store.fetch, store.insert, cache.get, cache.set, files.put,
              auth.actor, uuid.new
      errors: Unauthorized, Forbidden, NotFound, Invalid
      post: result.id != null
      on error Unauthorized: name != null
      on error Forbidden: name != null
      on error NotFound: name != null
      on error Invalid: name != null
    }

    auth op campaign(campaignId: string) -> Campaign {
      route: "GET /v1/campaigns/:campaignId"
      roles: advertiser, admin
      status: 200
      effects: store.fetch, auth.actor
      errors: Unauthorized, Forbidden, NotFound
      post: result.id != null
      on error Unauthorized: campaignId != null
      on error Forbidden: campaignId != null
      on error NotFound: campaignId != null
    }

    auth op campaigns() -> list<Campaign> {
      route: "GET /v1/campaigns"
      roles: advertiser, admin
      status: 200
      effects: store.find, auth.actor
      errors: Unauthorized, Forbidden
      post: result != null
      on error Unauthorized: result != null
      on error Forbidden: result != null
    }

    auth op campaignStats(campaignId: string) -> CampaignStats {
      route: "GET /v1/campaigns/:campaignId/stats"
      roles: advertiser, admin
      status: 200
      effects: store.fetch, analytics.select, auth.actor
      errors: Unauthorized, Forbidden, NotFound
      post: result.campaignId != null
      on error Unauthorized: campaignId != null
      on error Forbidden: campaignId != null
      on error NotFound: campaignId != null
    }

    auth op event(eventId: string) -> Event {
      route: "GET /v1/events/:eventId"
      roles: advertiser, admin
      status: 200
      effects: store.fetch, auth.actor
      errors: Unauthorized, Forbidden, NotFound
      post: result.id != null
      on error Unauthorized: eventId != null
      on error Forbidden: eventId != null
      on error NotFound: eventId != null
    }

    auth op board() -> Board {
      route: "GET /v1/board"
      roles: admin
      status: 200
      effects: store.count, store.aggregate, analytics.select, auth.actor
      errors: Unauthorized, Forbidden
      post: result.events >= 0
      on error Unauthorized: result != null
      on error Forbidden: result != null
    }

    // Closes the day: settles remaining reserved charges, writes a CSV export
    // and a signed act JSON into S3, stores the Act row.
    auth op closeDay(day: string) -> CloseAck {
      route: "POST /v1/billing/days"
      roles: admin
      status: 200
      effects: store.find, store.insert, store.updateWhere,
              files.put, signer.digest, signer.hmac, auth.actor, uuid.new
      errors: Unauthorized, Forbidden, Invalid, Conflict
      post: result.day != null
      on error Unauthorized: day != null
      on error Forbidden: day != null
      on error Invalid: day != null
      on error Conflict: day != null
    }

    auth op act(day: string) -> Act {
      route: "GET /v1/billing/days/:day/act"
      roles: admin
      status: 200
      effects: store.find, auth.actor
      errors: Unauthorized, Forbidden, NotFound
      post: result.day != null
      on error Unauthorized: day != null
      on error Forbidden: day != null
      on error NotFound: day != null
    }

    auth op exportCsv(day: string) -> bytes {
      route: "GET /v1/billing/days/:day/export.csv"
      roles: admin
      file: "text/csv", "export.csv"
      effects: store.find, files.getBytes, auth.actor
      errors: Unauthorized, Forbidden, NotFound
      post: result != null
      on error Unauthorized: day != null
      on error Forbidden: day != null
      on error NotFound: day != null
    }

    // Python screened an event; Node fences the pending row and settles it.
    job settleEvent(eventId: string, auctionId: string, campaignId: string,
                    advertiserId: string, kind: string, userId: string,
                    priceCents: int, valid: int, reasons: string, day: string) {
      on: events.event_verdict
      retry: 3
      effects: store.find, store.fetch, store.insert, store.update,
              store.updateWhere, store.count,
              mail.send, analytics.append
      errors: none
    }
  }
}

// The bidding worker. No SQL and no S3: it reads the campaign snapshots and
// pacing counters from Redis, runs the second-price auction and writes the bid
// record for the tracking door.
service Bidder : http {
  language: go
  uses cache: kv

  effects {
    allow cache.get, cache.set, cache.incr
  }

  contract {
    public op ping() -> { ok: bool } {
      route: "GET /v1/ping"
      status: 200
      errors: none
      post: result.ok
    }

    public op bid(placement: string, country: string, category: string,
                  userId: string, floorCents: int) -> BidResult {
      route: "POST /v1/bid"
      status: 200
      effects: cache.get, cache.set, cache.incr
      errors: Invalid
      post: result.priceCents >= 0
      on error Invalid: floorCents >= 0
    }
  }
}

// The antifraud consumer. No SQL and no S3: its state is Redis counters and
// the last impression time per auction; the verdict goes back on the queue.
service Antifraud : http {
  language: python
  uses fraud: kv(ttl: 604800s)
  uses events: queue

  effects {
    allow fraud.get, fraud.set, fraud.counter, events.publish
  }

  contract {
    public op ping() -> { ok: bool } {
      route: "GET /v1/ping"
      status: 200
      errors: none
      post: result.ok
    }

    job screen(eventId: string, auctionId: string, campaignId: string,
               advertiserId: string, kind: string, userId: string,
               priceCents: int, ip: string, userAgent: string,
               occurredAt: string, day: string) {
      on: events.ad_event
      retry: 3
      effects: fraud.get, fraud.set, fraud.counter, events.publish
      errors: none
    }
  }
}

environment dev {
  bind store -> postgres(host: "db", port: 5432)
  bind cache -> redis(host: "queue", port: 6379)
  bind fraud -> redis(host: "queue", port: 6379)
  bind events -> redis(host: "queue", port: 6379)
  bind files -> s3(host: "s3", port: 9000)
  bind analytics -> clickhouse(host: "olap", port: 8123)
  bind mail -> mailpit
  bind auth -> keycloak(host: "idp", import: "realm.json")
  bind signer -> local
  bind uuid -> local
  deploy docker
}

module rfspectrumauction @0.1.0 {
  meta {
    owner: "@genry"
    status: draft
    since: "2026-12-14"
  }
}

use capability arcod.std.sql @1
use capability arcod.std.queue @1
use capability arcod.std.blob @1
use capability arcod.std.mail @1
use capability arcod.std.identity @1
use capability arcod.std.olap @1
use capability arcod.std.ids @1

// A radio-frequency spectrum auction house. A regulator opens an auction and
// lists frequency blocks; licensed operators bid on a block with the band
// they intend to transmit in. At close Node freezes the lots, bids and the
// incumbent-station register into S3. The Go guard checks every bid against
// its block and against incumbents and rival bids (mutual interference), the
// Python pricer computes the second-price clearing and writes awards + CSV,
// and Node records the licences, registers them with the national registry,
// mails each winner and writes the award rows to ClickHouse.
//
//   Api (Node)     the door and the only SQL writer: auctions, lots, bids,
//                  licences. Fetches the incumbent register at close, freezes
//                  the snapshot, and finalises Python's awards.
//   Guard (Go)     consumer on auction_close_requested: reads snapshot from
//                  S3, rejects out-of-block, incumbent-overlap and mutually
//                  interfering bids, writes checked/<id>.json.
//   Pricer (Python) consumer on auction_checked: Vickrey second-price clearing
//                  with reserve, 5-year term and annual fee schedule, writes
//                  clearing/<id>.json + .csv.
//
// External systems: PostgreSQL, Redis (queue), MinIO/S3, Keycloak, Mailpit,
// ClickHouse and the national radio registry mock. Seven.

error Unauthorized status 401
error Forbidden status 403
error NotFound status 404
error Invalid status 400
error Conflict status 409
error Unavailable status 503

type Auction = {
  id: string,
  title: string,
  region: string,
  state: string,
  closesAt: datetime,
  createdAt: datetime
}

type AuctionView = {
  id: string,
  title: string,
  region: string,
  state: string,
  closesAt: datetime,
  createdAt: datetime,
  lotCount: int,
  bidCount: int
}

type Lot = {
  id: string,
  auctionId: string,
  blockCode: string,
  lowMhz: int,
  highMhz: int,
  reserveCents: int,
  state: string,
  winner: string,
  clearingCents: int,
  createdAt: datetime
}

type LotView = {
  id: string,
  auctionId: string,
  blockCode: string,
  lowMhz: int,
  highMhz: int,
  reserveCents: int,
  state: string,
  winner: string,
  clearingCents: int
}

type Bid = {
  id: string,
  auctionId: string,
  lotId: string,
  bidder: string,
  bidderEmail: email,
  centerMhz: int,
  bandwidthMhz: int,
  amountCents: int,
  state: string,
  createdAt: datetime
}

type BidView = {
  id: string,
  auctionId: string,
  lotId: string,
  bidder: string,
  bidderEmail: email,
  centerMhz: int,
  bandwidthMhz: int,
  amountCents: int,
  state: string,
  createdAt: datetime
}

type License = {
  id: string,
  auctionId: string,
  lotId: string,
  blockCode: string,
  holder: string,
  holderEmail: email,
  lowMhz: int,
  highMhz: int,
  priceCents: int,
  annualFeeCents: int,
  termYears: int,
  registryRef: string,
  state: string,
  createdAt: datetime
}

// One awarded licence per row for the ClickHouse dashboard.
type AuctionMetric = {
  id: string,
  auctionId: string,
  lotId: string,
  winner: string,
  clearingCents: int,
  validBids: int,
  disqualified: int,
  at: datetime
}

type Board = {
  auctions: int,
  lots: int,
  bids: int,
  licenses: int,
  totalCents: int,
  metrics: int
}

// The national register is somebody else's service: it returns incumbent
// assignments for a region and accepts awarded licences.
type Station = {
  callsign: string,
  blockCode: string,
  lowMhz: int,
  highMhz: int
}

type StationQuery = {
  region: string
}

type StationList = {
  region: string,
  stations: list<Station>
}

type RegistryLicense = {
  auctionId: string,
  lotId: string,
  blockCode: string,
  holder: string,
  lowMhz: int,
  highMhz: int
}

type RegistryAck = {
  accepted: bool,
  reference: string,
  reason: string
}

external service RadioRegistry : http {
  contract {
    op stations(query: StationQuery) -> StationList {
      route: "POST /v1/stations"
    }
    op register(license: RegistryLicense) -> RegistryAck {
      route: "POST /v1/licenses"
    }
  }
}

service Api : http {
  uses store: sql
  uses events: queue
  uses files: blob
  uses mail: mail
  uses auth: identity
  uses analytics: olap(orderBy: "at")
  uses uuid: ids

  roles: regulator, bidder, auditor

  effects {
    allow store.insert, store.fetch, store.find, store.update, store.count,
          store.aggregate,
          events.publish, files.getBytes, files.put, mail.send, auth.actor,
          analytics.select, analytics.append, uuid.new,
          RadioRegistry.stations, RadioRegistry.register
    deny net, fs, exec
  }

  rules {
    unique Lot.(auctionId, blockCode)
    unique Bid.(lotId, bidder)
    unique License.(auctionId, lotId)
    index Bid.auctionId
    index Bid.lotId
  }

  contract {
    public op ping() -> { ok: bool } {
      route: "GET /v1/ping"
      status: 200
      errors: none
      post: result.ok
    }

    auth op createAuction(title: string, region: string, closesAt: string) -> AuctionView {
      route: "POST /v1/auctions"
      roles: regulator
      status: 201
      effects: store.insert, auth.actor, uuid.new
      errors: Unauthorized, Forbidden, Invalid
      post: result.id != null
      on error Unauthorized: title != null
      on error Forbidden: title != null
      on error Invalid: title != null
    }

    auth op addLot(auctionId: string, blockCode: string, lowMhz: int, highMhz: int,
                   reserveCents: int) -> LotView {
      route: "POST /v1/auctions/:auctionId/lots"
      roles: regulator
      status: 201
      effects: store.fetch, store.insert, auth.actor, uuid.new
      errors: Unauthorized, Forbidden, NotFound, Invalid, Conflict
      post: result.id != null
      on error Unauthorized: auctionId != null
      on error Forbidden: auctionId != null
      on error NotFound: auctionId != null
      on error Invalid: blockCode != null
      on error Conflict: auctionId != null
    }

    auth op placeBid(lotId: string, centerMhz: int, bandwidthMhz: int,
                     amountCents: int) -> BidView {
      route: "POST /v1/lots/:lotId/bids"
      roles: bidder
      status: 201
      effects: store.fetch, store.find, store.insert, auth.actor, uuid.new
      errors: Unauthorized, Forbidden, NotFound, Invalid, Conflict, Unavailable
      post: result.id != null
      on error Unauthorized: lotId != null
      on error Forbidden: lotId != null
      on error NotFound: lotId != null
      on error Invalid: centerMhz > 0
      on error Conflict: lotId != null
      on error Unavailable: lotId != null
    }

    // The regulator closes the auction. Node fetches the national register,
    // freezes the lots, bids and incumbents in S3 and starts the guard.
    auth op closeAuction(auctionId: string) -> AuctionView {
      route: "POST /v1/auctions/:auctionId/close"
      roles: regulator
      status: 200
      effects: store.fetch, store.find, store.update, files.put,
              events.publish, auth.actor, RadioRegistry.stations
      errors: Unauthorized, Forbidden, NotFound, Invalid, Conflict, Unavailable
      post: result.state != null
      on error Unauthorized: auctionId != null
      on error Forbidden: auctionId != null
      on error NotFound: auctionId != null
      on error Invalid: auctionId != null
      on error Conflict: auctionId != null
      on error Unavailable: auctionId != null
    }

    auth op auction(auctionId: string) -> AuctionView {
      route: "GET /v1/auctions/:auctionId"
      roles: regulator, bidder, auditor
      status: 200
      effects: store.fetch, store.count, auth.actor
      errors: Unauthorized, Forbidden, NotFound
      post: result.id != null
      on error Unauthorized: auctionId != null
      on error Forbidden: auctionId != null
      on error NotFound: auctionId != null
    }

    auth op clearingFile(auctionId: string) -> bytes {
      route: "GET /v1/auctions/:auctionId/clearing.csv"
      roles: regulator, auditor
      file: "text/csv", "clearing.csv"
      effects: store.fetch, files.getBytes, auth.actor
      errors: Unauthorized, Forbidden, NotFound
      post: result != null
      on error Unauthorized: auctionId != null
      on error Forbidden: auctionId != null
      on error NotFound: auctionId != null
    }

    auth op board() -> Board {
      route: "GET /v1/board"
      roles: regulator, auditor
      status: 200
      effects: store.count, store.aggregate, analytics.select, auth.actor
      errors: Unauthorized, Forbidden
      post: result.auctions >= 0
      on error Unauthorized: result != null
      on error Forbidden: result != null
    }

    // Python priced the auction. Record each licence once, register it with
    // the national registry, mail the winner, update the lot and append the
    // analytical row. A redelivery of an awarded auction is a no-op.
    job finalizeAuction(auctionId: string, clearingKey: string, csvKey: string,
                        licenseCount: int, totalCents: int) {
      on: events.auction_priced
      retry: 3
      effects: store.fetch, store.find, store.insert, store.update,
              files.getBytes, mail.send, analytics.append,
              RadioRegistry.register
      errors: none
    }
  }
}

// The guard owns no table. It reads the frozen snapshot from S3, validates
// each bid's band against its lot and the incumbents and disqualifies the
// weaker of two overlapping rival bids, then writes checked/<id>.json.
service Guard : http {
  language: go
  uses events: queue
  uses files: blob

  effects {
    allow events.publish, files.get, files.put
  }

  contract {
    public op ping() -> { ok: bool } {
      route: "GET /v1/ping"
      status: 200
      errors: none
      post: result.ok
    }

    job validate(auctionId: string, snapshotKey: string, requestedAt: string) {
      on: events.auction_close_requested
      retry: 3
      effects: events.publish, files.get, files.put
      errors: none
    }
  }
}

// The pricer owns no table. It reads the checked lots and computes the
// second-price clearing with reserve: the highest valid bid wins and pays
// max(reserve, second-highest valid bid), or the reserve if it is the only
// valid bid. It writes clearing/<id>.json and .csv.
service Pricer : http {
  language: python
  uses events: queue
  uses files: blob

  effects {
    allow events.publish, files.get, files.put
  }

  contract {
    public op ping() -> { ok: bool } {
      route: "GET /v1/ping"
      status: 200
      errors: none
      post: result.ok
    }

    job price(auctionId: string, snapshotKey: string, checkedKey: string,
              validBids: int, disqualified: int) {
      on: events.auction_checked
      retry: 3
      effects: events.publish, files.get, files.put
      errors: none
    }
  }
}

environment dev {
  bind store -> postgres(host: "db", port: 5432)
  bind events -> redis(host: "queue", port: 6379)
  bind files -> s3(host: "s3", port: 9000)
  bind mail -> mailpit
  bind auth -> keycloak(host: "idp", import: "realm.json")
  bind analytics -> clickhouse(host: "olap", port: 8123)
  bind uuid -> local
  bind RadioRegistry -> endpoint(url: "http://registry:9095")
  deploy docker
}

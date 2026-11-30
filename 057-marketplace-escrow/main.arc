module marketplace_escrow @0.1.0 {
  meta {
    owner: "@genry"
    status: "draft"
    since: "2026-11-30"
  }
}

use capability arcod.std.sql @1
use capability arcod.std.queue @1
use capability arcod.std.blob @1
use capability arcod.std.mail @1
use capability arcod.std.identity @1
use capability arcod.std.ids @1

// A marketplace with escrow: a seller lists an offer, a buyer pays into the
// platform, and only after the payment clears does the platform split the
// money — commission to the platform, the rest to the seller. The split is
// computed by a Go consumer; the seller statement is laid out by a Python
// service; the Node edge stores the ledger, the statement bytes and the mail.

type Seller = {
  id: string,
  userId: string,
  displayName: string,
  email: string,
  country: string,
  plan: string,
  payoutAccount: string,
  status: string,
  createdAt: datetime
}

// An offer is a single priced listing. sold counts the orders that ever left
// the shelf, stock is what remains; the two never disagree because one
// updateWhere carries both steps.
type Offer = {
  id: string,
  sellerId: string,
  title: string,
  priceCents: int,
  currency: string,
  stock: int,
  sold: int,
  status: string,
  createdAt: datetime
}

// status: pending_payment | paid | settled | disputed | refunded.
// feeBps is frozen at order time: a later plan change must not reprice an
// order already in flight. feeCents and payoutCents are filled by the Go
// settlement consumer, never by the edge.
type Order = {
  id: string,
  buyerId: string,
  buyerEmail: string,
  sellerId: string,
  offerId: string,
  clientOrderId: string,
  amountCents: int,
  feeBps: int,
  feeCents: int,
  payoutCents: int,
  currency: string,
  status: string,
  paymentRef: string,
  refundRef: string,
  statementKey: string,
  mailedAt: datetime?,
  createdAt: datetime,
  paidAt: datetime?,
  settledAt: datetime?,
  disputedAt: datetime?
}

type Dispute = {
  id: string,
  orderId: string,
  buyerId: string,
  reason: string,
  status: string,
  resolution: string,
  createdAt: datetime,
  resolvedAt: datetime?
}

// One money movement. The id is deterministic (<orderId>:<kind>), so a retried
// consumer inserts nothing and the ledger cannot double-count a settlement.
type LedgerEntry = {
  id: string,
  orderId: string,
  sellerId: string,
  account: string,
  kind: string,
  amountCents: int,
  currency: string,
  createdAt: datetime
}

type Payout = {
  id: string,
  orderId: string,
  sellerId: string,
  amountCents: int,
  ref: string,
  status: string,
  createdAt: datetime
}

// The Go service's answer to a direct quote: the same integer split the
// consumer computes from the queue message.
type Quote = {
  feeCents: int,
  payoutCents: int
}

// The Python service's statement: the printable body and its byte length.
type Rendered = {
  body: string,
  bytes: int
}

type PaymentResult = {
  ref: string
}

error Unauthorized
error Invalid
error NotFound
error Conflict
error Forbidden

// The payment processor. The smoke mock answers 503 on the first charge and
// deduplicates both payout and refund by the order id.
external service Payments : http {
  contract {
    op charge(orderId: string, amountCents: int, currency: string) -> PaymentResult {
      route: "POST /v1/charge"
    }

    op payout(orderId: string, sellerId: string, amountCents: int, currency: string) -> PaymentResult {
      route: "POST /v1/payout"
    }

    op refund(orderId: string, amountCents: int, currency: string) -> PaymentResult {
      route: "POST /v1/refund"
    }
  }
}

// The Python statement service: fixed-width text, no money decisions.
external service StatementApi : http {
  contract {
    op render(sellerName: string, orderId: string, offerTitle: string, amountCents: int, feeCents: int, payoutCents: int, currency: string) -> Rendered {
      route: "POST /v1/render"
    }
  }
}

// The edge and the two Node consumers. It owns Postgres, the Redis queue, the
// S3 statement bytes, Mailpit and Keycloak.
service Api : http {
  uses store: sql(ttl: 31536000s)
  uses events: queue
  uses files: blob
  uses mail: mail
  uses auth: identity
  uses uuid: ids

  roles: admin

  effects {
    allow store.insert, store.fetch, store.find, store.update, store.updateWhere,
          store.count,
          events.publish, events.dead,
          files.putBytes, files.getBytes,
          mail.send, auth.actor, uuid.new,
          Payments.charge, Payments.refund, Payments.payout, StatementApi.render
    deny net, fs, exec
  }

  rules {
    unique Seller.userId
    unique Order.(buyerId, clientOrderId)
    unique Dispute.orderId
    unique Payout.orderId
  }

  contract {
    // One seller profile per identity. The plan decides the commission:
    // standard 10%, pro 5%, frozen onto each order.
    auth op createSeller(displayName: string, email: string, country: string, plan: string, payoutAccount: string) -> Seller {
      route: "POST /v1/sellers"
      effects: store.find, store.insert, auth.actor, uuid.new
      errors: Unauthorized, Invalid, Conflict
      post: result.id != null
      on error Unauthorized: displayName != null
      on error Invalid: displayName != null
      on error Conflict: displayName != null
    }

    auth op mySeller() -> Seller {
      route: "GET /v1/sellers/me"
      effects: store.find, auth.actor
      errors: Unauthorized, NotFound
      post: result.id != null
      on error Unauthorized: result != null
      on error NotFound: result != null
    }

    // Listing is a seller action; the profile row is the capability.
    auth op createOffer(title: string, priceCents: int, stock: int, currency: string = "EUR") -> Offer {
      route: "POST /v1/offers"
      effects: store.find, store.insert, auth.actor, uuid.new
      errors: Unauthorized, Invalid, Forbidden
      post: result.id != null
      on error Unauthorized: title != null
      on error Invalid: title != null
      on error Forbidden: title != null
    }

    // Public shelf: no actor, only active offers. sellerId narrows the list.
    public op offers(sellerId: string = "") -> list<Offer> {
      route: "GET /v1/offers"
      effects: store.find
      errors: none
      post: result != null
    }

    // Buying takes one unit off the shelf in one guarded step and queues the
    // charge. A repeated clientOrderId answers 200 with the same order.
    auth op placeOrder(offerId: string, clientOrderId: string, buyerEmail: string) -> Order {
      route: "POST /v1/orders"
      status: created 201, existed 200
      effects: store.fetch, store.find, store.insert, store.updateWhere,
              events.publish, auth.actor, uuid.new
      errors: Unauthorized, Invalid, NotFound, Conflict, Forbidden
      post: result.id != null
      on error Unauthorized: offerId != null
      on error Invalid: clientOrderId != null
      on error NotFound: offerId != null
      on error Conflict: offerId != null
      on error Forbidden: offerId != null
    }

    // The buyer, the seller of the order or an administrator may read it.
    auth op orderDetail(orderId: string) -> Order {
      route: "GET /v1/orders/:orderId"
      effects: store.fetch, store.find, auth.actor
      errors: Unauthorized, NotFound, Forbidden
      post: result.id != null
      on error Unauthorized: orderId != null
      on error NotFound: orderId != null
      on error Forbidden: orderId != null
    }

    // A settled order can be disputed by its buyer, once.
    auth op openDispute(orderId: string, reason: string) -> Dispute {
      route: "POST /v1/orders/:orderId/dispute"
      effects: store.fetch, store.find, store.insert, store.update, auth.actor, uuid.new
      errors: Unauthorized, Invalid, NotFound, Conflict, Forbidden
      post: result.id != null
      on error Unauthorized: orderId != null
      on error Invalid: reason != null
      on error NotFound: orderId != null
      on error Conflict: orderId != null
      on error Forbidden: orderId != null
    }

    // Platform arbitration: refund reverses the seller payout in the ledger
    // and at the processor; release returns the order to settled.
    auth op resolveDispute(disputeId: string, refund: bool = false) -> Dispute {
      route: "POST /v1/disputes/:disputeId/resolve"
      roles: admin
      effects: store.fetch, store.find, store.insert, store.update,
              Payments.refund, mail.send, auth.actor, uuid.new
      errors: Unauthorized, NotFound, Forbidden, Conflict
      post: result.id != null
      on error Unauthorized: disputeId != null
      on error NotFound: disputeId != null
      on error Forbidden: disputeId != null
      on error Conflict: disputeId != null
    }

    auth op ledger(orderId: string) -> list<LedgerEntry> {
      route: "GET /v1/orders/:orderId/ledger"
      effects: store.fetch, store.find, auth.actor
      errors: Unauthorized, NotFound, Forbidden
      post: result != null
      on error Unauthorized: orderId != null
      on error NotFound: orderId != null
      on error Forbidden: orderId != null
    }

    // The statement is a real download: the bytes the Python service laid out,
    // stored in S3 by the settlement consumer.
    auth op statement(orderId: string) -> bytes {
      route: "GET /v1/orders/:orderId/statement"
      file: "text/plain", "statement.txt"
      effects: store.fetch, files.getBytes, auth.actor
      errors: Unauthorized, NotFound, Forbidden, Conflict
      post: result != null
      on error Unauthorized: orderId != null
      on error NotFound: orderId != null
      on error Forbidden: orderId != null
      on error Conflict: orderId != null
    }

    // An operator replay of the settlement message. The Go consumer's kv
    // marker and the ledger ids make it a no-op, which is what the smoke
    // asserts.
    auth op resettle(orderId: string) -> Order {
      route: "POST /v1/orders/:orderId/resettle"
      roles: admin
      status: 200
      effects: store.fetch, events.publish, auth.actor
      errors: Unauthorized, NotFound, Forbidden, Conflict
      post: result.id != null
      on error Unauthorized: orderId != null
      on error NotFound: orderId != null
      on error Forbidden: orderId != null
      on error Conflict: orderId != null
    }

    public op dead() -> list<string> {
      route: "GET /v1/dead"
      effects: events.dead
      errors: none
      post: result != null
    }

    // Consumer 1: charge the buyer through the processor, mark the order paid
    // and hand the split to the Go service. A second delivery sees paid and
    // stops.
    job charge(orderId: string) {
      on: events.charge
      retry: 3
      effects: store.fetch, store.update, events.publish,
              Payments.charge, mail.send, uuid.new
      errors: none
    }

    // Consumer 2: record the split the Go service published. Ledger ids and
    // the order status make a redelivery write nothing twice.
    job recordSettlement(orderId: string, sellerId: string, amountCents: int, feeCents: int, payoutCents: int) {
      on: events.payouts
      retry: 3
      effects: store.fetch, store.find, store.insert, store.update,
              files.putBytes, mail.send, StatementApi.render,
              Payments.payout, uuid.new
      errors: none
    }
  }
}

// Go settlement engine. It owns no SQL: the queue message carries the amount
// and the frozen fee rate, the kv store carries the one-shot marker, and the
// computed split goes back on the queue. This is the first example where a Go
// service is a queue consumer rather than a request/response calculator.
service Settlement : http {
  language: go
  uses calcs: kv
  uses events: queue

  effects {
    allow calcs.get, calcs.set, calcs.has, events.publish
  }

  contract {
    public op ping() -> { ok: bool } {
      route: "GET /v1/settlement/ping"
      post: result.ok
    }

    public op quote(amountCents: int, feeBps: int) -> Quote {
      route: "POST /v1/settlement/quote"
      status: 200
      post: result.payoutCents >= 0
    }

    job settle(orderId: string, sellerId: string, buyerId: string, amountCents: int, feeBps: int) {
      on: events.settle
      retry: 3
    }
  }
}

// Python statement service. Stdlib only; it owns the text layout so the Node
// consumer stores bytes instead of formatting money.
service Statements : http {
  language: python

  contract {
    public op render(sellerName: string, orderId: string, offerTitle: string, amountCents: int, feeCents: int, payoutCents: int, currency: string) -> Rendered {
      route: "POST /v1/render"
      status: 200
      post: result.body != null
    }
  }
}

environment dev {
  bind store -> postgres(host: "db", port: 5432)
  bind events -> redis(host: "queue", port: 6379)
  bind files -> s3(host: "s3", port: 9000)
  bind mail -> mailpit
  bind auth -> keycloak(host: "idp", import: "realm.json")
  bind uuid -> local
  bind calcs -> redis(host: "queue", port: 6379)
  bind Payments -> endpoint(url: "http://localhost:8093")
  bind StatementApi -> endpoint(url: "http://service-statements:3000")
  deploy docker
}

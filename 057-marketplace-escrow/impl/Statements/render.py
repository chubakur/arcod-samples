# Stdlib-only body: the statement layout lives here, the split does not.
# The Node consumer stores these bytes in S3 and mails the seller a pointer,
# so a change of layout never changes a ledger number.
def render(input, io):
    seller_name = str(input.get("sellerName") or "")
    order_id = str(input.get("orderId") or "")
    offer_title = str(input.get("offerTitle") or "")
    amount = int(input.get("amountCents") or 0)
    fee = int(input.get("feeCents") or 0)
    payout = int(input.get("payoutCents") or 0)
    currency = str(input.get("currency") or "EUR")
    if not order_id or not seller_name:
        raise ArcError("Invalid")
    if fee + payout != amount:
        raise ArcError("Invalid")

    out = [
        "SELLER STATEMENT",
        "seller:   " + seller_name,
        "order:    " + order_id,
        "offer:    " + offer_title,
        "currency: " + currency,
        "",
        "gross amount: %d cents" % amount,
        "commission:   %d cents" % fee,
        "payout:       %d cents" % payout,
        "",
    ]
    body = "\n".join(out)
    return {"body": body + "\n", "bytes": len((body + "\n").encode("utf-8"))}

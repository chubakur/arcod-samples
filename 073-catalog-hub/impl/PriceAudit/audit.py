# The snapshot comes from S3, so the Python desk needs no SQL. Margin is
# weighted by the current catalog price, not by stock: a slow SKU still counts.
import json


def audit(input, io):
    product_id = str(input.get("productId") or "").strip()
    key = str(input.get("key") or "").strip()
    vendor_email = str(input.get("vendorEmail") or "").strip()
    slug = str(input.get("slug") or "").strip()
    at = str(input.get("at") or "").strip()
    if not product_id or not key:
        return {"ok": False, "skipped": True}

    text = io.blobGet(key)
    if not text:
        return {"ok": False, "skipped": True, "reason": "snapshot missing"}
    try:
        snapshot = json.loads(text)
    except Exception:
        return {"ok": False, "skipped": True, "reason": "snapshot invalid"}

    variants = snapshot.get("variants") or []
    revenue = 0
    cost = 0
    for variant in variants:
        try:
            price = int(variant.get("priceCents") or 0)
            unit_cost = int(variant.get("costCents") or 0)
        except (TypeError, ValueError):
            continue
        revenue += price
        cost += unit_cost
    if revenue <= 0:
        return {"ok": False, "skipped": True, "reason": "no priced variants"}

    margin_bps = int((revenue - cost) * 10000 / revenue)
    flagged = margin_bps < 1500
    for variant in variants:
        try:
            if int(variant.get("costCents") or 0) >= int(variant.get("priceCents") or 0):
                flagged = True
                break
        except (TypeError, ValueError):
            continue

    report_key = "audit/" + product_id + ".json"
    report = {
        "productId": product_id,
        "slug": slug,
        "vendorEmail": vendor_email,
        "marginBps": margin_bps,
        "flagged": flagged,
        "revenueCents": revenue,
        "costCents": cost,
        "variants": len(variants),
        "at": at,
    }
    io.blobPut(report_key, json.dumps(report, separators=(",", ":")), "application/json")
    io.counter("catalog:audits", 1)
    io.set("catalog:last-margin:" + product_id, str(margin_bps))
    io.publish("audit_ready", {
        "productId": product_id,
        "auditKey": report_key,
        "marginBps": margin_bps,
        "flagged": flagged,
        "at": at,
    })
    return {"ok": True, "productId": product_id, "marginBps": margin_bps, "flagged": flagged}

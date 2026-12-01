# Consumer 2. A marker per batch makes a redelivery a no-op. Counters are two
# Redis keys, so the edge reads one endpoint instead of scanning SQL.
def auditAccepted(input, io):
    batch_id = str(input.get("batchId") or "").strip()
    if not batch_id:
        return {"skipped": True}
    marker = "audit:" + batch_id
    if io.get(marker):
        return {"skipped": True}
    batches = int(io.get("audit:batches") or 0)
    vat = int(io.get("audit:vatCents") or 0)
    try:
        vat_cents = int(input.get("vatCents") or 0)
    except (TypeError, ValueError):
        vat_cents = 0
    io.set("audit:batches", batches + 1)
    io.set("audit:vatCents", vat + vat_cents)
    io.set(marker, 1)
    return {"ok": True}

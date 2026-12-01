# A marker per run makes a redelivery a no-op.
def auditPaid(input, io):
    run_id = str(input.get("runId") or "").strip()
    if not run_id:
        return {"skipped": True}
    marker = "paid:" + run_id
    if io.get(marker):
        return {"skipped": True}
    try:
        net = int(input.get("netCents") or 0)
    except (TypeError, ValueError):
        net = 0
    runs = int(io.get("paid:runs") or 0)
    total = int(io.get("paid:netCents") or 0)
    io.set("paid:runs", runs + 1)
    io.set("paid:netCents", total + net)
    io.set(marker, 1)
    return {"ok": True}

# Counters next to the incidents they describe. aggregate answers null for an
# empty set, so the average is clamped instead of leaking into the reply.
def serviceStats(input, io):
    service_id = str(input.get("serviceId") or "").strip()
    opened = io.count("Incident", {"where": {"serviceId": service_id}})
    resolved = io.count("Incident", {"where": {"serviceId": service_id, "status": "resolved"}})
    avg = io.aggregate("Incident", {
        "field": "mttrSeconds",
        "op": "avg",
        "where": {"serviceId": service_id, "status": "resolved"},
    })
    return {
        "opened": int(opened or 0),
        "resolved": int(resolved or 0),
        "mttrSeconds": int(avg or 0),
    }

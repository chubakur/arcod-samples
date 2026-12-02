# The first ack wins. The conditional update is the whole mechanism: a second
# caller finds status no longer "open" and gets the row it raced with.
def ack(input, io):
    incident_id = str(input.get("incidentId") or "").strip()
    actor_id = str(input.get("actorId") or "").strip()
    actor_email = str(input.get("actorEmail") or "").strip()
    try:
        mtta = int(input.get("mttaSeconds"))
    except (TypeError, ValueError):
        mtta = 0
    current = io.fetch("Incident", incident_id)
    if current is None:
        raise ArcError("NotFound")
    if current["status"] != "open":
        return current
    io.updateWhere("Incident", {"id": incident_id, "status": "open"}, {
        "status": "acked",
        "ackedAt": now(),
        "mttaSeconds": max(0, mtta),
        "commanderId": actor_id,
        "commanderEmail": actor_email,
    })
    return io.fetch("Incident", incident_id)

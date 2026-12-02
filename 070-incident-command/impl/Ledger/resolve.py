def resolve(input, io):
    incident_id = str(input.get("incidentId") or "").strip()
    actor_id = str(input.get("actorId") or "").strip()
    actor_email = str(input.get("actorEmail") or "").strip()
    try:
        mttr = int(input.get("mttrSeconds"))
    except (TypeError, ValueError):
        mttr = 0
    current = io.fetch("Incident", incident_id)
    if current is None:
        raise ArcError("NotFound")
    if current["status"] == "resolved":
        return current
    io.updateWhere("Incident", {"id": incident_id, "status": current["status"]}, {
        "status": "resolved",
        "resolvedAt": now(),
        "mttrSeconds": max(0, mttr),
        "commanderId": actor_id,
        "commanderEmail": actor_email,
    })
    return io.fetch("Incident", incident_id)

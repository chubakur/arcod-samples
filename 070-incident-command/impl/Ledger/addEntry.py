def addEntry(input, io):
    incident_id = str(input.get("incidentId") or "").strip()
    kind = str(input.get("kind") or "note").strip()
    actor_id = str(input.get("actorId") or "").strip()
    actor_email = str(input.get("actorEmail") or "").strip()
    body = str(input.get("text") or "").strip()
    if not incident_id:
        raise ArcError("Invalid")
    return io.insert("TimelineEntry", {
        "id": io.new(),
        "incidentId": incident_id,
        "kind": kind,
        "actorId": actor_id,
        "actorEmail": actor_email,
        "text": body,
        "at": now(),
    })

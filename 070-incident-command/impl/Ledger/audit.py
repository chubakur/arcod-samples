# The consumer writes the trail entry a request only published. A retried
# message can write the same text twice; ids differ, and the timeline is
# ordered, not deduplicated.
def audit(input, io):
    incident_id = str(input.get("incidentId") or "").strip()
    kind = str(input.get("kind") or "note").strip()
    actor_id = str(input.get("actorId") or "").strip()
    body = str(input.get("text") or "").strip()
    if not incident_id:
        return {"ok": False}
    current = io.fetch("Incident", incident_id)
    if current is None:
        return {"ok": False}
    io.insert("TimelineEntry", {
        "id": io.new(),
        "incidentId": incident_id,
        "kind": kind,
        "actorId": actor_id,
        "actorEmail": "",
        "text": body,
        "at": now(),
    })
    return {"ok": True}

def timeline(input, io):
    incident_id = str(input.get("incidentId") or "").strip()
    found = io.find("TimelineEntry", {
        "where": {"incidentId": incident_id},
        "order": "at asc",
        "limit": 500,
    })
    return found["items"]

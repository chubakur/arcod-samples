def listEvidence(input, io):
    incident_id = str(input.get("incidentId") or "").strip()
    found = io.find("Evidence", {
        "where": {"incidentId": incident_id},
        "order": "createdAt asc",
        "limit": 200,
    })
    return found["items"]

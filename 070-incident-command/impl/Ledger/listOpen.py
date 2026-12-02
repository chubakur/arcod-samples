def listOpen(input, io):
    service_id = str(input.get("serviceId") or "").strip()
    found = io.find("Incident", {
        "where": {"serviceId": service_id},
        "order": "openedAt desc",
        "limit": 50,
    })
    return [row for row in found["items"] if row.get("status") != "resolved"]

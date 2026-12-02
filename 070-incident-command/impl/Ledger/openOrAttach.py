# The invariant: one open incident per fingerprint. The lookup and the insert
# are two statements, so two alerts of one storm can still open two incidents
# until a transaction spans them (issue #98).
def openOrAttach(input, io):
    service_id = str(input.get("serviceId") or "").strip()
    fingerprint = str(input.get("fingerprint") or "").strip()
    title = str(input.get("title") or "").strip()
    severity = str(input.get("severity") or "").strip().upper()
    commander_id = str(input.get("commanderId") or "").strip()
    commander_email = str(input.get("commanderEmail") or "").strip()
    if not service_id or not fingerprint or not title:
        raise ArcError("Invalid")
    found = io.find("Incident", {
        "where": {"serviceId": service_id, "fingerprint": fingerprint},
        "order": "openedAt desc",
        "limit": 20,
    })
    for row in found["items"]:
        if row.get("status") != "resolved":
            return {"incident": row, "created": False}
    row = io.insert("Incident", {
        "id": io.new(),
        "serviceId": service_id,
        "fingerprint": fingerprint,
        "title": title,
        "severity": severity or "SEV3",
        "status": "open",
        "alerts": 0,
        "commanderId": commander_id,
        "commanderEmail": commander_email,
        "openedAt": now(),
        "ackedAt": "",
        "resolvedAt": "",
        "mttaSeconds": 0,
        "mttrSeconds": 0,
    })
    return {"incident": row, "created": True}

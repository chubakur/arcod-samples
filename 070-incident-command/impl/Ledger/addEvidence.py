# The row is created unsealed: the object is already in S3, the hash is the
# sealer's job, and a crash between the two leaves a visible unsealed row.
def addEvidence(input, io):
    incident_id = str(input.get("incidentId") or "").strip()
    key = str(input.get("key") or "").strip()
    name = str(input.get("name") or "").strip()
    try:
        size = int(input.get("size"))
    except (TypeError, ValueError):
        size = 0
    if not incident_id or not key:
        raise ArcError("Invalid")
    return io.insert("Evidence", {
        "id": io.new(),
        "incidentId": incident_id,
        "key": key,
        "name": name,
        "size": max(0, size),
        "prev": "",
        "sha256": "",
        "chain": "",
        "sealedAt": "",
        "createdAt": now(),
    })

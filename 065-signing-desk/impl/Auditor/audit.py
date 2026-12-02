# GET /v1/audit/:envelopeId re-derives the chain and reports whether it is intact.
def audit(input, io):
    envelope_id = str(input.get("envelopeId") or "").strip()
    entries = [row for _, row in _items(io, envelope_id)]
    entries.sort(key=lambda row: int(row.get("seq") or 0))
    prev = "genesis"
    valid = True
    for row in entries:
        expected = _link(prev, str(row.get("action") or ""), str(row.get("actor") or ""), str(row.get("detail") or ""))
        if expected != row.get("hash"):
            valid = False
        prev = str(row.get("hash") or "")
    return {
        "envelopeId": envelope_id,
        "entries": entries,
        "count": len(entries),
        "valid": valid,
    }

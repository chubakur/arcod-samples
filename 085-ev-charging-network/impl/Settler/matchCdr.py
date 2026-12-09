# The roaming partner knows a station and Wh, not our session id. Python reads
# the manifests Node listed, picks the closest energy, and checks the money.
# A result is published either way; the door owns the row.
import json


def _as_int(value):
    try:
        return int(value or 0)
    except (TypeError, ValueError):
        return 0


def matchCdr(input, io):
    cdr_id = str(input.get("cdrId") or "")
    energy = _as_int(input.get("energyWh"))
    amount = _as_int(input.get("amountCents"))
    keys = input.get("candidateKeys") or []
    if not cdr_id or energy <= 0:
        return {"ok": False, "skipped": True}

    best = None
    for key in keys:
        raw = io.blobGet(str(key))
        if not raw:
            continue
        try:
            session = json.loads(raw)
        except ValueError:
            continue
        session_energy = _as_int(session.get("energyWh"))
        diff = abs(session_energy - energy)
        if best is None or diff < best[0]:
            best = (diff, session, str(key))

    if best is None:
        note = "no completed session on station"
        io.publish("cdr_result", {
            "cdrId": cdr_id,
            "result": "disputed",
            "sessionId": "",
            "note": note,
        })
        return {"ok": True, "result": "disputed"}

    diff, session, key = best
    session_id = str(session.get("id") or "")
    tolerance = max(50, int(energy * 0.05))
    if diff > tolerance:
        note = "nearest session " + session_id + " differs by " + str(diff) + " Wh"
        result = "disputed"
    else:
        expected = _as_int(session.get("priceCents"))
        if abs(expected - amount) > 2:
            note = "amount " + str(amount) + " != expected " + str(expected)
            result = "disputed"
        else:
            note = "matched " + key + " at " + str(diff) + " Wh"
            result = "matched"

    io.publish("cdr_result", {
        "cdrId": cdr_id,
        "result": result,
        "sessionId": session_id,
        "note": note,
    })
    return {"ok": True, "result": result, "sessionId": session_id, "note": note}

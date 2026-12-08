# The screener reads two S3 objects: the declaration snapshot Node wrote and
# the denied-party list an operator registered. Matching is token based, the
# evidence is a CSV and the score goes back on the queue. Python owns no table.
import csv
import json


class _Sink:
    def __init__(self):
        self.parts = []

    def write(self, chunk):
        self.parts.append(chunk)
        return len(chunk)


STOP = {"ltd", "llc", "co", "gmbh", "sa", "ag", "trading", "imports", "import",
        "export", "group", "the", "of", "and", "for", "inc"}


def _tokens(value):
    text = str(value or "").lower()
    cleaned = []
    for ch in text:
        cleaned.append(ch if ch.isalnum() else " ")
    return {part for part in "".join(cleaned).split() if part and part not in STOP}


def screen(input, io):
    declaration_id = str(input.get("declarationId") or "")
    snapshot_key = str(input.get("snapshotKey") or "")
    parties_key = str(input.get("partiesKey") or "")
    if not declaration_id or not snapshot_key:
        return {"ok": False, "skipped": True}

    raw = io.blobGet(snapshot_key)
    if raw is None:
        return {"ok": False, "reason": "snapshot_missing"}
    raw_parties = io.blobGet(parties_key)
    if raw_parties is None:
        return {"ok": False, "reason": "parties_missing"}
    try:
        snapshot = json.loads(raw)
        denied = json.loads(raw_parties)
    except ValueError:
        return {"ok": False, "reason": "invalid_json"}

    importer = str(snapshot.get("importer") or "")
    origin = str(snapshot.get("originCountry") or "").upper()
    importer_tokens = _tokens(importer)
    lines = snapshot.get("lines") or []
    goods = " ".join(str(line.get("description") or "") for line in lines)
    goods_tokens = _tokens(goods)

    best_score = 0
    best_reason = "no match"
    rows = []
    for party in denied.get("parties") or []:
        names = [party.get("name")] + list(party.get("aliases") or [])
        countries = [str(code).upper() for code in (party.get("countries") or [])]
        score = 0
        reason = ""
        for name in names:
            name_tokens = _tokens(name)
            if not name_tokens:
                continue
            if name_tokens == importer_tokens:
                score = max(score, 100)
                reason = "importer name matches " + str(party.get("name"))
            elif len(name_tokens & importer_tokens) >= 2:
                score = max(score, 90)
                reason = "importer tokens match " + str(party.get("name"))
            elif len(name_tokens & goods_tokens) >= 2:
                score = max(score, 85)
                reason = "goods tokens match " + str(party.get("name"))
        if origin and origin in countries:
            if score < 75:
                score = 75
                reason = "origin " + origin + " is listed for " + str(party.get("name"))
        if score > 0:
            rows.append([importer, str(party.get("name") or ""), score, reason])
            if score > best_score:
                best_score = score
                best_reason = reason

    if not rows:
        rows.append([importer, "", 0, "no denied party matched"])

    sink = _Sink()
    writer = csv.writer(sink, lineterminator="\n")
    writer.writerow(["subject", "matchedParty", "score", "reason"])
    for row in rows:
        writer.writerow(row)
    writer.writerow(["SUMMARY", importer, best_score, best_reason])

    evidence_key = "evidence/" + declaration_id + ".csv"
    io.blobPut(evidence_key, "".join(sink.parts), "text/csv; charset=utf-8")
    io.publish("screening_done", {
        "declarationId": declaration_id,
        "hits": len(rows),
        "riskScore": best_score,
        "reason": best_reason,
        "evidenceKey": evidence_key,
    })
    return {"ok": True, "riskScore": best_score, "evidenceKey": evidence_key}

# Fatigue is Python's job. The leg hours and the duty minutes come from the two
# S3 objects, the rotation row is fetched over SQL, and the per-crew CSV is
# written back to S3. The score is a simple weighted duty figure, not a model:
# the point is that a second runtime can read what Node wrote and what Go
# checked.
import csv
import json


class _Sink:
    def __init__(self):
        self.parts = []

    def write(self, chunk):
        self.parts.append(chunk)
        return len(chunk)


def _hour(value):
    text = str(value or "")
    if len(text) < 13 or text[10] != "T":
        return -1
    try:
        return int(text[11:13])
    except ValueError:
        return -1


def fatigue(input, io):
    rotation_id = str(input.get("rotationId") or "")
    input_key = str(input.get("inputKey") or "")
    legs_key = str(input.get("legsKey") or "")
    if not rotation_id or not input_key or not legs_key:
        return {"ok": False, "skipped": True}

    raw = io.blobGet(input_key)
    legs_raw = io.blobGet(legs_key)
    if raw is None or legs_raw is None:
        return {"ok": False, "reason": "snapshot_missing"}
    try:
        snapshot = json.loads(raw)
        legs = json.loads(legs_raw)
    except ValueError:
        return {"ok": False, "reason": "invalid_json"}

    duty = int(snapshot.get("dutyMinutes") or 0)
    block = 0
    night = 0
    for leg in legs:
        block += int(leg.get("blockMinutes") or 0)
        hour = _hour(leg.get("depAt"))
        if hour >= 20 or 0 <= hour < 6:
            night += 1

    score = min(100, duty // 10 + len(legs) * 5 + night * 8)

    sink = _Sink()
    writer = csv.writer(sink, lineterminator="\n")
    writer.writerow(["crewCode", "name", "role", "dutyMinutes", "blockMinutes", "nightLegs", "fatigueScore"])
    for slot in snapshot.get("assignments") or []:
        writer.writerow([
            str(slot.get("crewCode") or ""),
            str(slot.get("name") or ""),
            str(slot.get("role") or ""),
            duty,
            block,
            night,
            score,
        ])
    writer.writerow(["SUMMARY", "", "", duty, block, night, score])

    report_key = "reports/" + rotation_id + ".csv"
    io.blobPut(report_key, "".join(sink.parts), "text/csv; charset=utf-8")
    io.publish("rotation_scored", {
        "rotationId": rotation_id,
        "fatigueScore": score,
        "reportKey": report_key,
        "violations": int(input.get("violations") or 0),
        "checkedAt": str(input.get("checkedAt") or ""),
    })
    return {"ok": True, "fatigueScore": score, "nightLegs": night, "blockMinutes": block}

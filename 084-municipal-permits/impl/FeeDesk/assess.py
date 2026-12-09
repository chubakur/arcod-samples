# FeeDesk is Python's part of the chain. It reads the snapshot Node wrote,
# prices the permit from the city schedule, opens the invoice at the gateway
# and publishes the fee. The gateway URL reaches this consumer (#131); a 503
# is raised so the queue retries the job instead of silently keeping a stale fee.
import csv
import json


class _Sink:
    def __init__(self):
        self.parts = []

    def write(self, chunk):
        self.parts.append(chunk)
        return len(chunk)


BASE_CENTS = {"building": 12000, "event": 8000, "sign": 3000}
ZONE_FACTOR = {"residential": 1.2, "commercial": 1.5, "historic": 2.0, "industrial": 1.0}


def _fee(kind, zone, area):
    base = BASE_CENTS.get(kind, 5000)
    factor = ZONE_FACTOR.get(zone, 1.0)
    if kind == "event":
        extra = area * 20
    elif kind == "building":
        extra = ((area + 49) // 50) * 1500
    else:
        extra = area * 5
    return int(round(base * factor + extra))


def assess(input, io):
    application_id = str(input.get("applicationId") or "")
    snapshot_key = str(input.get("snapshotKey") or "")
    if not application_id or not snapshot_key:
        return {"ok": False, "skipped": True}

    raw = io.blobGet(snapshot_key)
    if raw is None:
        return {"ok": False, "reason": "snapshot_missing"}
    try:
        snapshot = json.loads(raw)
    except ValueError:
        return {"ok": False, "reason": "invalid_snapshot"}

    kind = str(snapshot.get("kind") or "")
    zone = str(snapshot.get("zone") or "")
    area = int(snapshot.get("areaSqm") or 0)
    address = str(snapshot.get("address") or "")
    if not kind or area <= 0:
        return {"ok": False, "reason": "incomplete_snapshot"}

    fee = _fee(kind, zone, area)
    reply = io.remote("CityPay", "invoice", {
        "applicationId": application_id,
        "amountCents": fee,
        "memo": kind + " permit " + address,
    })
    status = int((reply or {}).get("status") or 0)
    if status < 200 or status >= 300:
        # The job retry is the recovery path; the gateway mock answers 503 once.
        raise RuntimeError("citypay invoice answered " + str(status))
    body = (reply or {}).get("body") or {}
    reference = str(body.get("reference") or "")
    if not reference:
        raise RuntimeError("citypay invoice carried no reference")

    sink = _Sink()
    writer = csv.writer(sink, lineterminator="\n")
    writer.writerow(["applicationId", "kind", "zone", "areaSqm", "feeCents"])
    writer.writerow([application_id, kind, zone, area, fee])
    notice_key = "fees/" + application_id + ".csv"
    io.blobPut(notice_key, "".join(sink.parts), "text/csv; charset=utf-8")

    io.publish("fee_assessed", {
        "applicationId": application_id,
        "amountCents": fee,
        "reference": reference,
        "noticeKey": notice_key,
    })
    return {"ok": True, "feeCents": fee, "reference": reference, "noticeKey": notice_key}

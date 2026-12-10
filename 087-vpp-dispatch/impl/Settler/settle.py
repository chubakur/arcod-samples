# The settler reads the meter snapshot Go froze and the nomination Node sealed,
# prices the imbalance, asks the grid operator, and answers with the CSV. It
# writes no SQL: the settlement row belongs to the door.
import csv
import json
from io import StringIO


def _signed_cents(imbalance_wh, tariff_cents):
    # A shortfall is bought at 1.5x the tariff; a surplus is sold at 0.8x.
    if imbalance_wh < 0:
        factor = 1.5
        sign = 1
    else:
        factor = 0.8
        sign = -1
    cents = int(round(abs(imbalance_wh) * float(tariff_cents) * factor / 1000.0))
    return sign * cents


def settle(input, io):
    settlement_id = str(input.get("settlementId") or "")
    window_id = str(input.get("windowId") or "")
    site_id = str(input.get("siteId") or "")
    hour = int(input.get("hour") or 0)
    snapshot_key = str(input.get("snapshotKey") or "")
    plan_key = str(input.get("planKey") or "")
    tariff = int(input.get("tariffCentsPerKwh") or 0)
    if not settlement_id or not snapshot_key or not plan_key:
        return {"ok": False, "skipped": True}

    raw = io.blobGet(snapshot_key)
    if raw is None:
        return {"ok": False, "reason": "snapshot_missing"}
    try:
        snapshot = json.loads(raw)
    except ValueError:
        return {"ok": False, "reason": "snapshot_invalid"}
    plan_raw = io.blobGet(plan_key)
    if plan_raw is None:
        return {"ok": False, "reason": "plan_missing"}
    try:
        plan = json.loads(plan_raw)
    except ValueError:
        return {"ok": False, "reason": "plan_invalid"}

    setpoints = plan.get("setpointsKw") or []
    if hour < 0 or hour >= len(setpoints):
        return {"ok": False, "reason": "hour_outside_plan"}
    planned_kw = int(setpoints[hour] or 0)
    planned_wh = planned_kw * 1000
    metered_wh = int(snapshot.get("totalWh") or input.get("totalWh") or 0)
    imbalance_wh = metered_wh - planned_wh
    amount_cents = _signed_cents(imbalance_wh, tariff)

    csv_key = "settlements/" + settlement_id + ".csv"
    sink = StringIO()
    writer = csv.writer(sink, lineterminator="\n")
    writer.writerow(["settlementId", "windowId", "siteId", "hour",
                     "meteredKwh", "plannedKwh", "imbalanceKwh", "amountCents"])
    writer.writerow([settlement_id, window_id, site_id, hour,
                     round(metered_wh / 1000.0, 3), round(planned_wh / 1000.0, 3),
                     round(imbalance_wh / 1000.0, 3), amount_cents])
    io.blobPut(csv_key, sink.getvalue(), "text/csv; charset=utf-8")

    reply = io.remote("Grid", "imbalance", {
        "windowId": window_id,
        "siteId": site_id,
        "imbalanceWh": imbalance_wh,
        "amountCents": amount_cents,
    })
    status = int((reply or {}).get("status") or 0)
    if status < 200 or status >= 300:
        raise RuntimeError("grid operator answered " + str(status))
    body = (reply or {}).get("body") or {}
    if not body.get("accepted"):
        raise RuntimeError("grid operator refused the imbalance")
    reference = str(body.get("reference") or "")
    if not reference:
        raise RuntimeError("grid operator carried no reference")

    io.queuePublish("settled", {
        "settlementId": settlement_id,
        "meteredWh": metered_wh,
        "plannedWh": planned_wh,
        "imbalanceWh": imbalance_wh,
        "amountCents": amount_cents,
        "csvKey": csv_key,
        "gridRef": reference,
        "occurredAt": str(snapshot.get("closedAt") or ""),
    })
    return {"ok": True, "imbalanceWh": imbalance_wh, "amountCents": amount_cents}

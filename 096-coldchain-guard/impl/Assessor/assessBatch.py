# Turns the checked batch summary into severity and lost units. Severity is
# driven by minutes outside the window and how far the reading left it:
# critical >= 120 min or >= 5.0 C, major >= 30 min or >= 2.0 C, otherwise
# minor. Critical loses all units, major half, minor a tenth (at least one).
# Writes assessment JSON and CSV to S3, appends ColdMetric to ClickHouse and
# publishes assessment_ready for the Node SQL writer.
import csv
import json
from datetime import datetime, timezone
from io import StringIO


def assessBatch(input, io):
    batch_id = str(input.get("batchId") or "").strip()
    shipment_id = str(input.get("shipmentId") or "").strip()
    sensor_id = str(input.get("sensorId") or "").strip()
    summary_key = str(input.get("summaryKey") or "").strip()
    if not batch_id or not shipment_id or not summary_key:
        return {"ok": False, "reason": "missing_input"}

    raw = io.blobGet(summary_key)
    if raw is None:
        return {"ok": False, "reason": "summary_missing"}
    try:
        summary = json.loads(raw)
    except ValueError:
        return {"ok": False, "reason": "invalid_json"}

    readings = int(input.get("readings") or summary.get("readings") or 0)
    min_temp = int(input.get("minTempX10") or summary.get("minTempX10") or 0)
    max_temp = int(input.get("maxTempX10") or summary.get("maxTempX10") or 0)
    excursion = int(input.get("excursionMinutes") or summary.get("excursionMinutes") or 0)
    limit_min = int(input.get("limitMinX10") or summary.get("limitMinX10") or 0)
    limit_max = int(input.get("limitMaxX10") or summary.get("limitMaxX10") or 0)
    units = int(input.get("units") or summary.get("units") or 0)
    lot_code = str(input.get("lotCode") or summary.get("lotCode") or "")
    reason = str(input.get("reason") or summary.get("reason") or "within_range")

    if excursion <= 0:
        severity = "none"
        lost_units = 0
    else:
        delta = max(0, max_temp - limit_max) + max(0, limit_min - min_temp)
        if excursion >= 120 or delta >= 50:
            severity = "critical"
            lost_units = units
        elif excursion >= 30 or delta >= 20:
            severity = "major"
            lost_units = (units + 1) // 2
        else:
            severity = "minor"
            lost_units = max(1, (units + 9) // 10)
        if lost_units > units:
            lost_units = units
        if lost_units < 0:
            lost_units = 0

    now = datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
    assessment = {
        "batchId": batch_id,
        "shipmentId": shipment_id,
        "sensorId": sensor_id,
        "readings": readings,
        "minTempX10": min_temp,
        "maxTempX10": max_temp,
        "limitMinX10": limit_min,
        "limitMaxX10": limit_max,
        "excursionMinutes": excursion,
        "units": units,
        "lostUnits": lost_units,
        "severity": severity,
        "reason": reason,
        "lotCode": lot_code,
    }
    summary_out_key = "assessments/" + batch_id + ".json"
    csv_key = "assessments/" + batch_id + ".csv"
    io.blobPut(summary_out_key, json.dumps(assessment, separators=(",", ":")), "application/json")

    sink = StringIO()
    writer = csv.writer(sink, lineterminator="\n")
    writer.writerow([
        "batchId", "shipmentId", "lotCode", "minTempX10", "maxTempX10",
        "limitMinX10", "limitMaxX10", "excursionMinutes", "lostUnits", "severity",
    ])
    writer.writerow([
        batch_id, shipment_id, lot_code, min_temp, max_temp,
        limit_min, limit_max, excursion, lost_units, severity,
    ])
    io.blobPut(csv_key, sink.getvalue(), "text/csv")

    io.olapAppend("ColdMetric", {
        "id": "cm-" + batch_id,
        "batchId": batch_id,
        "shipmentId": shipment_id,
        "lotCode": lot_code,
        "sensorId": sensor_id,
        "readings": readings,
        "minTempX10": min_temp,
        "maxTempX10": max_temp,
        "excursionMinutes": excursion,
        "lostUnits": lost_units,
        "severity": severity,
        "recordedAt": now,
    }, {"idempotencyKey": "cold-batch:" + batch_id})

    io.queuePublish("assessment_ready", {
        "batchId": batch_id,
        "shipmentId": shipment_id,
        "sensorId": sensor_id,
        "readings": readings,
        "minTempX10": min_temp,
        "maxTempX10": max_temp,
        "excursionMinutes": excursion,
        "limitMinX10": limit_min,
        "limitMaxX10": limit_max,
        "units": units,
        "lotCode": lot_code,
        "lostUnits": lost_units,
        "severity": severity,
        "reason": reason,
        "summaryKey": summary_out_key,
        "csvKey": csv_key,
    })
    return {
        "ok": True,
        "batchId": batch_id,
        "severity": severity,
        "lostUnits": lost_units,
        "excursionMinutes": excursion,
    }

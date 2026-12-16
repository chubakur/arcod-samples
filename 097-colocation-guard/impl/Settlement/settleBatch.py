# Turns the checked PDU summary into severity and overage charge. The tariff
# comes from the external UtilityMeter HTTP service via io.remote in this
# Python job. Writes assessment JSON and CSV to S3, appends PowerMetric to
# ClickHouse and publishes assessment_ready for the Node SQL writer.
import csv
import json
from datetime import datetime, timezone
from io import StringIO


def _text(input, key, fallback=""):
    value = input.get(key)
    if value is None:
        return fallback
    return str(value).strip()


def _int(input, key, fallback=0):
    value = input.get(key)
    if value is None or value == "":
        return int(fallback)
    return int(value)


def settleBatch(input, io):
    batch_id = _text(input, "batchId")
    contract_id = _text(input, "contractId")
    summary_key = _text(input, "summaryKey")
    if not batch_id or not contract_id or not summary_key:
        return {"ok": False, "reason": "missing_input"}

    raw = io.blobGet(summary_key)
    if raw is None:
        return {"ok": False, "reason": "summary_missing"}
    try:
        summary = json.loads(raw)
    except ValueError:
        return {"ok": False, "reason": "invalid_json"}

    customer_id = _text(input, "customerId", str(summary.get("customerId") or ""))
    hall_id = _text(input, "hallId", str(summary.get("hallId") or ""))
    region = _text(input, "region", str(summary.get("region") or ""))
    code = _text(input, "code", str(summary.get("code") or ""))
    pdu_id = _text(input, "pduId", str(summary.get("pduId") or ""))
    readings = _int(input, "readings", summary.get("readings") or 0)
    peak_watts = _int(input, "peakWatts", summary.get("peakWatts") or 0)
    energy_wh = _int(input, "energyWh", summary.get("energyWh") or 0)
    overage_wh = _int(input, "overageWh", summary.get("overageWh") or 0)
    over_limit_minutes = _int(input, "overLimitMinutes", summary.get("overLimitMinutes") or 0)
    contracted_kw = _int(input, "contractedKw", summary.get("contractedKw") or 0)
    reason = _text(input, "reason", str(summary.get("reason") or "within_budget"))
    if contracted_kw < 1:
        raise RuntimeError("contract snapshot carries no power limit")
    if not region:
        raise RuntimeError("contract snapshot carries no region")

    reply = io.remote("UtilityMeter", "tariff", {"region": region})
    status = int((reply or {}).get("status") or 0)
    tariff = ((reply or {}).get("body") or {})
    if status != 200 or not tariff:
        raise RuntimeError("UtilityMeter answered " + str(status))
    cents_per_kwh = int(tariff.get("centsPerKwh") or 0)
    escalation_bp = int(tariff.get("escalationBp") or 0)
    if cents_per_kwh < 1:
        raise RuntimeError("UtilityMeter returned no tariff")

    limit_watts = contracted_kw * 1000
    excess_bp = 0
    if peak_watts > limit_watts:
        excess_bp = (peak_watts - limit_watts) * 10000 // limit_watts
    if over_limit_minutes <= 0 and excess_bp <= 0:
        severity = "none"
    elif over_limit_minutes >= 180 or excess_bp >= 2000:
        severity = "critical"
    elif over_limit_minutes >= 60 or excess_bp >= 1000:
        severity = "major"
    else:
        severity = "minor"

    charge_cents = 0
    if overage_wh > 0:
        charge_cents = (overage_wh * cents_per_kwh * (10000 + escalation_bp) + 5000000) // 10000000

    now = datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
    assessment = {
        "batchId": batch_id,
        "contractId": contract_id,
        "customerId": customer_id,
        "hallId": hall_id,
        "region": region,
        "code": code,
        "pduId": pdu_id,
        "readings": readings,
        "peakWatts": peak_watts,
        "energyWh": energy_wh,
        "overageWh": overage_wh,
        "overLimitMinutes": over_limit_minutes,
        "contractedKw": contracted_kw,
        "severity": severity,
        "chargeCents": charge_cents,
        "tariffCentsPerKwh": cents_per_kwh,
        "reason": reason,
    }
    summary_out_key = "assessments/" + batch_id + ".json"
    csv_key = "assessments/" + batch_id + ".csv"
    io.blobPut(summary_out_key, json.dumps(assessment, separators=(",", ":")), "application/json")

    sink = StringIO()
    writer = csv.writer(sink, lineterminator="\n")
    writer.writerow([
        "batchId", "contractId", "code", "pduId", "peakWatts", "contractedKw",
        "energyWh", "overageWh", "overLimitMinutes", "severity",
        "chargeCents", "tariffCentsPerKwh",
    ])
    writer.writerow([
        batch_id, contract_id, code, pdu_id, peak_watts, contracted_kw,
        energy_wh, overage_wh, over_limit_minutes, severity,
        charge_cents, cents_per_kwh,
    ])
    io.blobPut(csv_key, sink.getvalue(), "text/csv")

    io.olapAppend("PowerMetric", {
        "id": "pm-" + batch_id,
        "batchId": batch_id,
        "contractId": contract_id,
        "customerId": customer_id,
        "hallId": hall_id,
        "region": region,
        "pduId": pdu_id,
        "readings": readings,
        "peakWatts": peak_watts,
        "energyWh": energy_wh,
        "overageWh": overage_wh,
        "overLimitMinutes": over_limit_minutes,
        "chargeCents": charge_cents,
        "severity": severity,
        "recordedAt": now,
    }, {"idempotencyKey": "power-batch:" + batch_id})

    io.queuePublish("assessment_ready", {
        "batchId": batch_id,
        "contractId": contract_id,
        "customerId": customer_id,
        "hallId": hall_id,
        "region": region,
        "pduId": pdu_id,
        "readings": readings,
        "peakWatts": peak_watts,
        "energyWh": energy_wh,
        "overageWh": overage_wh,
        "overLimitMinutes": over_limit_minutes,
        "contractedKw": contracted_kw,
        "code": code,
        "severity": severity,
        "chargeCents": charge_cents,
        "tariffCentsPerKwh": cents_per_kwh,
        "reason": reason,
        "summaryKey": summary_out_key,
        "csvKey": csv_key,
    })
    return {
        "ok": True,
        "batchId": batch_id,
        "severity": severity,
        "chargeCents": charge_cents,
        "overLimitMinutes": over_limit_minutes,
    }

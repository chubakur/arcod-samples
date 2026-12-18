# Insures an assessed loan: reads the assessment, asks the external Insurer
# for risk basis points, per-day rate and base premium, computes premium and
# tax, writes the policy certificate CSV and policies/<id>.json, appends
# LoanMetric to ClickHouse and publishes loan_decided for the Node SQL writer.
import csv
import json
from datetime import datetime, timezone
from io import StringIO


def _text(source, key, fallback=""):
    value = source.get(key)
    if value is None:
        return fallback
    return str(value).strip()


def _int(source, key, fallback=0):
    value = source.get(key)
    if value is None or value == "":
        return int(fallback)
    return int(value)


def _round_div(value, divisor):
    divisor = int(divisor)
    if divisor <= 0:
        return 0
    return (int(value) + divisor // 2) // divisor


def insureLoan(input, io):
    loan_id = _text(input, "loanId")
    assessment_key = _text(input, "assessmentKey")
    if not loan_id or not assessment_key:
        return {"ok": False, "reason": "missing_input"}
    raw_assessment = io.blobGet(assessment_key)
    if raw_assessment is None:
        return {"ok": False, "reason": "assessment_missing"}
    try:
        assessment = json.loads(raw_assessment)
    except ValueError:
        return {"ok": False, "reason": "invalid_json"}

    number = _text(assessment, "number")
    borrower_email = _text(assessment, "borrowerEmail")
    borrower_name = _text(assessment, "borrowerName")
    artifact_code = _text(assessment, "artifactCode")
    destination_city = _text(assessment, "destinationCity")
    distance_km = _int(assessment, "distanceKm")
    days = _int(assessment, "days")
    crate_temp = _int(assessment, "crateTempC")
    value_cents = _int(assessment, "valueCents")
    fragile = bool(assessment.get("fragile"))
    assessment_state = _text(assessment, "state", "rejected")
    assessment_reason = _text(assessment, "reason", "rejected")
    now = datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
    policy_key = "policies/" + loan_id + ".json"
    metric_id = "lm-" + loan_id

    if assessment_state != "approved":
        policy = {
            "loanId": loan_id,
            "number": number,
            "borrowerEmail": borrower_email,
            "borrowerName": borrower_name,
            "artifactCode": artifact_code,
            "destinationCity": destination_city,
            "days": days,
            "distanceKm": distance_km,
            "crateTempC": crate_temp,
            "state": "rejected",
            "reason": assessment_reason,
            "coverageCents": 0,
            "premiumCents": 0,
            "taxCents": 0,
            "totalCents": 0,
            "policyNo": "",
            "quoteNo": "",
            "csvKey": "",
            "decidedAt": now,
        }
        io.blobPut(policy_key, json.dumps(policy, separators=(",", ":")), "application/json")
        io.olapAppend("LoanMetric", {
            "id": metric_id,
            "loanId": loan_id,
            "artifactCode": artifact_code,
            "destinationCity": destination_city,
            "days": days,
            "distanceKm": distance_km,
            "coverageCents": 0,
            "premiumCents": 0,
            "taxCents": 0,
            "totalCents": 0,
            "state": "rejected",
            "recordedAt": now,
        }, {"idempotencyKey": "insure:" + loan_id})
        io.queuePublish("loan_decided", {
            "loanId": loan_id,
            "policyKey": policy_key,
            "state": "rejected",
            "reason": assessment_reason,
        })
        return {"ok": True, "loanId": loan_id, "state": "rejected", "reason": assessment_reason}

    reply = io.remote("Insurer", "quote", {
        "artifactCode": artifact_code,
        "valueCents": value_cents,
        "destinationCity": destination_city,
        "days": days,
        "distanceKm": distance_km,
        "fragile": fragile,
    })
    status = int((reply or {}).get("status") or 0)
    body = (reply or {}).get("body") or {}
    if status != 200 or not body:
        raise RuntimeError("Insurer answered " + str(status))
    quote_no = _text(body, "quoteNo")
    if not quote_no:
        raise RuntimeError("Insurer issued no quoteNo")
    risk_bps = _int(body, "riskBps")
    per_day_cents = _int(body, "perDayCents")
    base_cents = _int(body, "baseCents")

    coverage_cents = value_cents
    risk_cents = _round_div(coverage_cents * risk_bps, 10000)
    premium_cents = base_cents + risk_cents + days * per_day_cents
    tax_cents = _round_div(premium_cents * 200, 1000)
    total_cents = premium_cents + tax_cents
    policy_no = "POL-" + number

    csv_key = "policies/" + loan_id + ".csv"
    sink = StringIO()
    writer = csv.writer(sink, lineterminator="\n")
    writer.writerow([
        "loanId", "number", "policyNo", "borrowerEmail", "artifactCode",
        "destinationCity", "coverageCents", "premiumCents", "taxCents",
        "totalCents", "quoteNo",
    ])
    writer.writerow([
        loan_id, number, policy_no, borrower_email, artifact_code,
        destination_city, coverage_cents, premium_cents, tax_cents,
        total_cents, quote_no,
    ])
    io.blobPut(csv_key, sink.getvalue(), "text/csv")

    policy = {
        "loanId": loan_id,
        "number": number,
        "borrowerEmail": borrower_email,
        "borrowerName": borrower_name,
        "artifactCode": artifact_code,
        "destinationCity": destination_city,
        "days": days,
        "distanceKm": distance_km,
        "crateTempC": crate_temp,
        "state": "insured",
        "reason": "",
        "coverageCents": coverage_cents,
        "premiumCents": premium_cents,
        "taxCents": tax_cents,
        "totalCents": total_cents,
        "policyNo": policy_no,
        "quoteNo": quote_no,
        "csvKey": csv_key,
        "decidedAt": now,
    }
    io.blobPut(policy_key, json.dumps(policy, separators=(",", ":")), "application/json")
    io.olapAppend("LoanMetric", {
        "id": metric_id,
        "loanId": loan_id,
        "artifactCode": artifact_code,
        "destinationCity": destination_city,
        "days": days,
        "distanceKm": distance_km,
        "coverageCents": coverage_cents,
        "premiumCents": premium_cents,
        "taxCents": tax_cents,
        "totalCents": total_cents,
        "state": "insured",
        "recordedAt": now,
    }, {"idempotencyKey": "insure:" + loan_id})
    io.queuePublish("loan_decided", {
        "loanId": loan_id,
        "policyKey": policy_key,
        "state": "insured",
        "reason": "",
    })
    return {
        "ok": True,
        "loanId": loan_id,
        "state": "insured",
        "premiumCents": premium_cents,
        "totalCents": total_cents,
        "policyNo": policy_no,
    }

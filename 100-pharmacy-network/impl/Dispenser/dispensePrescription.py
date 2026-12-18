# Verifies the batch with the external Manufacturer service, computes the
# insurance coverage and patient copay, writes labels/<id>.csv, prepared/<id>.json
# and DispenseMetric in ClickHouse, then publishes prescription_prepared for the
# Node SQL writer.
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


def dispensePrescription(input, io):
    prescription_id = _text(input, "prescriptionId")
    checked_key = _text(input, "checkedKey")
    if not prescription_id or not checked_key:
        return {"ok": False, "reason": "missing_input"}

    raw = io.blobGet(checked_key)
    if raw is None:
        return {"ok": False, "reason": "checked_missing"}
    try:
        checked = json.loads(raw)
    except ValueError:
        return {"ok": False, "reason": "invalid_json"}

    number = str(checked.get("number") or "")
    patient_email = str(checked.get("patientEmail") or "")
    branch_id = str(checked.get("branchId") or "")
    branch_code = str(checked.get("branchCode") or "")
    drug_sku = str(checked.get("drugSku") or "")
    drug_name = str(checked.get("drugName") or "")
    quantity = int(checked.get("quantity") or 0)
    insurance_covered = bool(checked.get("insuranceCovered"))
    unit_price_cents = int(checked.get("unitPriceCents") or 0)
    lot_id = str(checked.get("lotId") or "")
    batch_no = str(checked.get("batchNo") or "")
    marking_code = str(checked.get("markingCode") or "")
    gtin = str(checked.get("gtin") or "")

    now = datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
    approved = bool(checked.get("approved"))
    reason = str(checked.get("reason") or "rejected")
    verify_no = ""
    total_cents = 0
    rebate_cents = 0
    covered_cents = 0
    copay_cents = 0
    label_key = ""

    if approved:
        reply = io.remote("Manufacturer", "verifyBatch", {
            "sku": drug_sku,
            "batchNo": batch_no,
            "markingCode": marking_code,
            "quantity": quantity,
        })
        status = int((reply or {}).get("status") or 0)
        body = (reply or {}).get("body") or {}
        if status != 200 or not body:
            raise RuntimeError("Manufacturer answered " + str(status))
        if not bool(body.get("authentic")):
            approved = False
            reason = "counterfeit"
        else:
            verify_no = str(body.get("verifyNo") or "")
            if not verify_no:
                raise RuntimeError("Manufacturer issued no verifyNo")
            rebate_cents = int(body.get("rebateCents") or 0)
            total_cents = unit_price_cents * quantity
            if insurance_covered:
                covered_cents = (total_cents - rebate_cents) * 60 // 100
            copay_cents = total_cents - rebate_cents - covered_cents
            if copay_cents < 0:
                copay_cents = 0
            reason = "ok"

    state = "approved" if approved else "rejected"
    prepared_key = "prepared/" + prescription_id + ".json"
    if approved:
        label_key = "labels/" + prescription_id + ".csv"
        sink = StringIO()
        writer = csv.writer(sink, lineterminator="\n")
        writer.writerow([
            "prescriptionId", "number", "patientEmail", "branchCode", "drugSku",
            "drugName", "quantity", "batchNo", "markingCode", "verifyNo",
            "totalCents", "rebateCents", "coveredCents", "copayCents",
        ])
        writer.writerow([
            prescription_id, number, patient_email, branch_code, drug_sku,
            drug_name, quantity, batch_no, marking_code, verify_no,
            total_cents, rebate_cents, covered_cents, copay_cents,
        ])
        io.blobPut(label_key, sink.getvalue(), "text/csv")

    prepared = {
        "prescriptionId": prescription_id,
        "number": number,
        "patientEmail": patient_email,
        "branchId": branch_id,
        "branchCode": branch_code,
        "drugSku": drug_sku,
        "drugName": drug_name,
        "quantity": quantity,
        "insuranceCovered": insurance_covered,
        "unitPriceCents": unit_price_cents,
        "approved": approved,
        "state": state,
        "reason": reason,
        "lotId": lot_id,
        "batchNo": batch_no,
        "markingCode": marking_code,
        "gtin": gtin,
        "verifyNo": verify_no,
        "totalCents": total_cents,
        "rebateCents": rebate_cents,
        "coveredCents": covered_cents,
        "copayCents": copay_cents,
        "labelKey": label_key,
        "preparedAt": now,
    }
    io.blobPut(prepared_key, json.dumps(prepared, separators=(",", ":")), "application/json")

    if approved:
        io.olapAppend("DispenseMetric", {
            "id": "dm-" + prescription_id,
            "prescriptionId": prescription_id,
            "branchCode": branch_code,
            "drugSku": drug_sku,
            "quantity": quantity,
            "totalCents": total_cents,
            "rebateCents": rebate_cents,
            "coveredCents": covered_cents,
            "copayCents": copay_cents,
            "state": "dispensed",
            "recordedAt": now,
        }, {"idempotencyKey": "dispense:" + prescription_id})

    io.queuePublish("prescription_prepared", {
        "prescriptionId": prescription_id,
        "preparedKey": prepared_key,
        "state": state,
        "reason": reason,
    })
    return {
        "ok": True,
        "prescriptionId": prescription_id,
        "state": state,
        "reason": reason,
        "copayCents": copay_cents,
    }

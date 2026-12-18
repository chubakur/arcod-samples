# Asks the external Manufacturer service for an RMA, writes the return act CSV
# returns/<returnId>.csv and ReturnMetric in ClickHouse, then publishes
# return_decided for the Node SQL writer.
import csv
import json
from datetime import datetime, timezone
from io import StringIO


def _text(input, key, fallback=""):
    value = input.get(key)
    if value is None:
        return fallback
    return str(value).strip()


def returnPrescription(input, io):
    return_id = _text(input, "returnId")
    prescription_id = _text(input, "prescriptionId")
    return_key = _text(input, "returnKey")
    if not return_id or not prescription_id or not return_key:
        return {"ok": False, "reason": "missing_input"}

    raw = io.blobGet(return_key)
    if raw is None:
        return {"ok": False, "reason": "return_missing"}
    try:
        snapshot = json.loads(raw)
    except ValueError:
        return {"ok": False, "reason": "invalid_json"}

    number = str(snapshot.get("number") or "")
    patient_email = str(snapshot.get("patientEmail") or "")
    branch_code = str(snapshot.get("branchCode") or "")
    drug_sku = str(snapshot.get("drugSku") or "")
    quantity = int(snapshot.get("quantity") or 0)
    batch_no = str(snapshot.get("batchNo") or "")
    marking_code = str(snapshot.get("markingCode") or "")
    reason = str(snapshot.get("reason") or "")

    reply = io.remote("Manufacturer", "requestRma", {
        "sku": drug_sku,
        "batchNo": batch_no,
        "markingCode": marking_code,
        "quantity": quantity,
        "reason": reason,
    })
    status = int((reply or {}).get("status") or 0)
    body = (reply or {}).get("body") or {}
    if status != 200 or not body:
        raise RuntimeError("Manufacturer answered " + str(status))
    approved = bool(body.get("approved"))
    credit_cents = int(body.get("creditCents") or 0) if approved else 0
    rma_no = str(body.get("rmaNo") or "") if approved else ""
    state = "approved" if approved else "rejected"

    now = datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
    act_key = "returns/" + return_id + ".csv"
    sink = StringIO()
    writer = csv.writer(sink, lineterminator="\n")
    writer.writerow([
        "returnId", "prescriptionId", "number", "patientEmail", "branchCode",
        "drugSku", "batchNo", "markingCode", "quantity", "reason",
        "rmaNo", "approved", "creditCents",
    ])
    writer.writerow([
        return_id, prescription_id, number, patient_email, branch_code,
        drug_sku, batch_no, marking_code, quantity, reason,
        rma_no, "yes" if approved else "no", credit_cents,
    ])
    io.blobPut(act_key, sink.getvalue(), "text/csv")

    io.olapAppend("ReturnMetric", {
        "id": "rm-" + return_id,
        "returnId": return_id,
        "prescriptionId": prescription_id,
        "branchCode": branch_code,
        "drugSku": drug_sku,
        "quantity": quantity,
        "reason": reason,
        "state": state,
        "creditCents": credit_cents,
        "recordedAt": now,
    }, {"idempotencyKey": "return:" + return_id})

    io.queuePublish("return_decided", {
        "returnId": return_id,
        "prescriptionId": prescription_id,
        "state": state,
        "rmaNo": rma_no,
        "creditCents": credit_cents,
        "reason": reason,
        "actKey": act_key,
    })
    return {
        "ok": True,
        "returnId": return_id,
        "state": state,
        "creditCents": credit_cents,
    }

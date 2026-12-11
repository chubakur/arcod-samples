# The customs desk is Python: it reads the sealed manifest from S3, asks the
# gateway, writes the duty receipt as CSV and answers on the queue. It writes
# no SQL — the door books the invoice.
import csv
import json
from io import StringIO


def screen(input, io):
    container_id = str(input.get("containerId") or "")
    code = str(input.get("code") or "")
    manifest_key = str(input.get("manifestKey") or "")
    shipper = str(input.get("shipper") or "")
    value_cents = int(input.get("declaredValueCents") or 0)
    released = bool(input.get("released"))
    reference = str(input.get("reference") or "")
    duty_rate_bp = int(input.get("dutyRateBp") or 0)
    if not container_id or not manifest_key:
        return {"ok": False, "skipped": True}
    if not reference:
        raise RuntimeError("the decision carries no reference")

    raw = io.blobGet(manifest_key)
    if raw is None:
        raise RuntimeError("manifest is missing")
    try:
        manifest = json.loads(raw)
    except ValueError:
        raise RuntimeError("manifest is not JSON")
    hs_code = str(manifest.get("hsCode") or "")
    if not hs_code:
        raise RuntimeError("manifest carries no hsCode")

    # The desk answered at the door; the duty is the declared value at the
    # rate the desk named. A hold carries no duty.
    duty_cents = 0
    if released:
        duty_cents = int(round(value_cents * duty_rate_bp / 10000.0))

    sink = StringIO()
    writer = csv.writer(sink)
    writer.writerow(["container", "hsCode", "shipper", "valueCents", "decision", "dutyCents", "reference"])
    writer.writerow([code, hs_code, shipper, value_cents,
                     "released" if released else "hold", duty_cents, reference])
    csv_key = "receipts/" + code + "-" + reference + ".csv"
    io.blobPut(csv_key, sink.getvalue(), "text/csv; charset=utf-8")

    io.queuePublish("customs_decided", {
        "containerId": container_id,
        "released": released,
        "reference": reference,
        "dutyCents": duty_cents,
        "csvKey": csv_key,
    })
    return {"ok": True, "released": released, "dutyCents": duty_cents}


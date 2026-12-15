# The reserver owns no table. It reads the snapshot and the Go screening,
# computes the payable reserve (coverage minus deductible, capped by the claimed
# amount), splits it into installments and writes reserves/<id>.json + .csv.
import csv
import json
from datetime import date, timedelta
from io import StringIO


def reserve(input, io):
    claim_id = str(input.get("claimId") or "")
    snapshot_key = str(input.get("snapshotKey") or "")
    screening_key = str(input.get("screeningKey") or "")
    risk_level = str(input.get("riskLevel") or "low")
    if not claim_id or not snapshot_key or not screening_key:
        return {"ok": False, "reason": "missing_input"}

    snap_raw = io.blobGet(snapshot_key)
    screen_raw = io.blobGet(screening_key)
    if snap_raw is None or screen_raw is None:
        return {"ok": False, "reason": "object_missing"}
    try:
        snap = json.loads(snap_raw)
        screen = json.loads(screen_raw)
    except ValueError:
        return {"ok": False, "reason": "invalid_json"}

    amount = int(snap.get("amountCents") or 0)
    limit = int(snap.get("coverageLimitCents") or 0)
    deductible = int(snap.get("deductibleCents") or 0)
    covered = min(amount, limit) - deductible
    if covered < 0:
        covered = 0
    if risk_level == "high":
        payable = 0
    else:
        payable = covered
    if payable >= 50000:
        installments = 2
    elif payable > 0:
        installments = 1
    else:
        installments = 0

    rows = []
    if installments > 0:
        base = payable // installments
        remainder = payable - base * installments
        today = date.today()
        for index in range(1, installments + 1):
            part = base + (remainder if index == installments else 0)
            due = today + timedelta(days=30 * (index - 1))
            rows.append({
                "claimId": claim_id,
                "policyNo": str(snap.get("policyNo") or ""),
                "installment": index,
                "dueDate": due.isoformat(),
                "amountCents": part,
            })

    doc = {
        "claimId": claim_id,
        "policyNo": str(snap.get("policyNo") or ""),
        "riskLevel": risk_level,
        "riskScore": int(screen.get("riskScore") or 0),
        "flags": list(screen.get("flags") or []),
        "amountCents": amount,
        "coverageLimitCents": limit,
        "deductibleCents": deductible,
        "reserveCents": covered,
        "payableCents": payable,
        "installments": installments,
        "rows": rows,
    }
    json_key = "reserves/" + claim_id + ".json"
    csv_key = "reserves/" + claim_id + ".csv"
    io.blobPut(json_key, json.dumps(doc, separators=(",", ":")), "application/json")

    sink = StringIO()
    writer = csv.writer(sink, lineterminator="\n")
    writer.writerow(["claimId", "policyNo", "installment", "dueDate", "amountCents"])
    for row in rows:
        writer.writerow([
            row["claimId"],
            row["policyNo"],
            row["installment"],
            row["dueDate"],
            row["amountCents"],
        ])
    io.blobPut(csv_key, sink.getvalue(), "text/csv")

    io.queuePublish("claim_reserved", {
        "claimId": claim_id,
        "reserveKey": json_key,
        "csvKey": csv_key,
        "riskLevel": risk_level,
        "reserveCents": covered,
        "payableCents": payable,
        "installments": installments,
    })
    return {"ok": True, "reserveCents": covered, "payableCents": payable, "installments": installments}

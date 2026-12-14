# The settler owns no table. It reads the guard's manifest and the rate card
# frozen at upload, splits each work between writer and publisher by basis
# points, merges the batch into the period statement set and writes both the
# JSON and the CSV to S3. A repeated batch id is included once.
import csv
import json
from io import StringIO


def settle(input, io):
    batch_id = str(input.get("batchId") or "")
    period = str(input.get("period") or "")
    manifest_key = str(input.get("manifestKey") or "")
    rates_key = str(input.get("ratesKey") or "")
    if not batch_id or not period or not manifest_key or not rates_key:
        return {"ok": False, "reason": "missing_input"}

    raw = io.blobGet(manifest_key)
    rates_raw = io.blobGet(rates_key)
    if raw is None or rates_raw is None:
        return {"ok": False, "reason": "object_missing"}
    try:
        manifest = json.loads(raw)
        rates = json.loads(rates_raw)
    except ValueError:
        return {"ok": False, "reason": "invalid_json"}

    json_key = "statements/" + period + "/statements.json"
    csv_key = "statements/" + period + "/royalties.csv"
    doc = {"period": period, "batches": [], "statements": []}
    old = io.blobGet(json_key)
    if old:
        try:
            loaded = json.loads(old)
            if isinstance(loaded, dict) and str(loaded.get("period") or "") == period:
                doc["batches"] = [str(x) for x in (loaded.get("batches") or [])]
                doc["statements"] = list(loaded.get("statements") or [])
        except ValueError:
            doc = {"period": period, "batches": [], "statements": []}

    if batch_id in doc["batches"]:
        total = sum(int(row.get("amountCents") or 0) for row in doc["statements"])
        io.queuePublish("settlement_ready", {
            "period": period,
            "statementsKey": json_key,
            "csvKey": csv_key,
            "totalCents": total,
            "statementCount": len(doc["statements"]),
            "lineCount": int(manifest.get("lineCount") or 0),
            "included": int(manifest.get("included") or 0),
            "unmatched": int(manifest.get("unmatched") or 0),
            "grossCents": int(manifest.get("grossCents") or 0),
        })
        return {"ok": True, "skipped": True}

    by_payee = {}
    for row in doc["statements"]:
        key = (str(row.get("payee") or ""), str(row.get("role") or ""))
        slot = by_payee.setdefault(key, {"amountCents": 0, "plays": 0})
        slot["amountCents"] += int(row.get("amountCents") or 0)
        slot["plays"] += int(row.get("plays") or 0)

    for line in manifest.get("lines") or []:
        isrc = str(line.get("isrc") or "")
        rate = rates.get(isrc)
        if not rate:
            continue
        gross = int(line.get("grossCents") or 0)
        plays = int(line.get("plays") or 0)
        writer_bps = int(rate.get("writerBps") or 0)
        writer = gross * writer_bps // 10000
        publisher = gross - writer
        writer_key = (str(rate.get("writerEmail") or ""), "writer")
        publisher_key = (str(rate.get("publisherEmail") or ""), "publisher")
        if writer_key[0]:
            slot = by_payee.setdefault(writer_key, {"amountCents": 0, "plays": 0})
            slot["amountCents"] += writer
            slot["plays"] += plays
        if publisher_key[0]:
            slot = by_payee.setdefault(publisher_key, {"amountCents": 0, "plays": 0})
            slot["amountCents"] += publisher
            slot["plays"] += plays

    statements = []
    for (payee, role), slot in sorted(by_payee.items(), key=lambda kv: (-kv[1]["amountCents"], kv[0])):
        if not payee or slot["amountCents"] <= 0:
            continue
        statements.append({
            "payee": payee,
            "role": role,
            "amountCents": slot["amountCents"],
            "plays": slot["plays"],
        })

    doc["batches"].append(batch_id)
    doc["statements"] = statements
    io.blobPut(json_key, json.dumps(doc, separators=(",", ":")), "application/json")

    sink = StringIO()
    writer = csv.writer(sink, lineterminator="\n")
    writer.writerow(["period", "payee", "role", "amountCents", "plays"])
    for row in statements:
        writer.writerow([period, row["payee"], row["role"], row["amountCents"], row["plays"]])
    io.blobPut(csv_key, sink.getvalue(), "text/csv")

    total = sum(int(row["amountCents"]) for row in statements)
    io.queuePublish("settlement_ready", {
        "period": period,
        "statementsKey": json_key,
        "csvKey": csv_key,
        "totalCents": total,
        "statementCount": len(statements),
        "lineCount": int(manifest.get("lineCount") or 0),
        "included": int(manifest.get("included") or 0),
        "unmatched": int(manifest.get("unmatched") or 0),
        "grossCents": int(manifest.get("grossCents") or 0),
    })
    return {"ok": True, "statements": len(statements), "totalCents": total}

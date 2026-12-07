# Python owns the statement: Node writes the rows as one S3 object, Python
# turns them into a CSV, writes the CSV back and increments a Redis counter.
# The Python body allowlist has no csv module, so the columns are joined by
# hand (gap: #113). The service deliberately declares no sql: a Python sql
# service still ships every DTO as a table and collides on the shared
# arcod_migrations (#110).
def csv_cell(value):
    text = str(value if value is not None else "")
    if any(ch in text for ch in ',"' + chr(10) + chr(13)):
        return '"' + text.replace('"', '""') + '"'
    return text


def statement(input, io):
    statement_id = str(input.get("statementId") or "").strip()
    account_id = str(input.get("accountId") or "").strip()
    source_key = str(input.get("sourceKey") or "").strip()
    period = str(input.get("period") or "").strip()
    if not statement_id or not account_id or not source_key or not period:
        return {"skipped": True}

    raw = io.blobGet(source_key)
    if not raw:
        return {"skipped": True, "reason": "source object missing"}
    data = json.loads(raw)
    entries = data.get("rows") or []
    total = 0
    for row in entries:
        try:
            total += int(row.get("amountMinor") or 0)
        except (TypeError, ValueError):
            pass

    lines = ["id,transferId,direction,amountMinor,memo,createdAt"]
    for row in entries:
        lines.append(",".join([
            csv_cell(row.get("id", "")),
            csv_cell(row.get("transferId", "")),
            csv_cell(row.get("direction", "")),
            csv_cell(row.get("amountMinor", 0)),
            csv_cell(row.get("memo", "")),
            csv_cell(row.get("createdAt", "")),
        ]))
    csv_text = chr(10).join(lines) + chr(10)
    blob_key = "statements/" + statement_id + ".csv"
    io.blobPut(blob_key, csv_text, "text/csv")

    built = int(io.counter("statements:built", 1) or 0)
    io.publish("statement_ready", {
        "statementId": statement_id,
        "accountId": account_id,
        "blobKey": blob_key,
        "rows": len(entries),
        "totalMinor": total,
        "at": str(input.get("at") or ""),
    })
    return {"ok": True, "rows": len(entries), "totalMinor": total, "built": built}

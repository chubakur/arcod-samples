# The statement is built from the same manifests the auditor read, not from a
# SQL projection: Python owns no table, so a second read of the bytes is the
# consistency check. csv.writer needs a sink because io.StringIO is absent.
import csv
import json


class _Sink:
    def __init__(self):
        self.parts = []

    def write(self, chunk):
        self.parts.append(chunk)
        return len(chunk)


def _as_int(value):
    try:
        return int(value or 0)
    except (TypeError, ValueError):
        return 0


def buildStatement(input, io):
    invoice_id = str(input.get("invoiceId") or "")
    operator_id = str(input.get("operatorId") or "")
    period = str(input.get("period") or "")
    keys = input.get("keys") or []
    if not invoice_id or not operator_id or not period:
        return {"ok": False, "skipped": True}

    sink = _Sink()
    writer = csv.writer(sink, lineterminator="\n")
    writer.writerow(["sessionId", "stationId", "driverId", "energyWh", "priceCents", "endedAt"])
    sessions = 0
    energy_total = 0
    amount_total = 0
    for key in keys:
        raw = io.blobGet(str(key))
        if not raw:
            continue
        try:
            row = json.loads(raw)
        except ValueError:
            continue
        sessions += 1
        energy = _as_int(row.get("energyWh"))
        price = _as_int(row.get("priceCents"))
        energy_total += energy
        amount_total += price
        writer.writerow([
            str(row.get("id") or ""),
            str(row.get("stationId") or ""),
            str(row.get("driverId") or ""),
            energy,
            price,
            str(row.get("endedAt") or ""),
        ])

    csv_key = "statements/" + operator_id + "/" + period + "-" + invoice_id + ".csv"
    io.blobPut(csv_key, "".join(sink.parts), "text/csv; charset=utf-8")
    io.publish("statement_ready", {
        "invoiceId": invoice_id,
        "sessions": sessions,
        "energyWh": energy_total,
        "amountCents": amount_total,
        "csvKey": csv_key,
    })
    return {
        "ok": True,
        "sessions": sessions,
        "energyWh": energy_total,
        "amountCents": amount_total,
        "csvKey": csv_key,
    }

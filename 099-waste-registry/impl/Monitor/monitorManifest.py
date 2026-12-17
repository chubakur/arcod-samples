# Turns the inspector decision into a disposal ticket. Accepted weight is
# confirmed with the external LandfillGate service via io.remote; the tariff
# plus the eco levy, ticket JSON/CSV and ClickHouse EcoMetric are produced
# here and ticket_ready wakes the Node SQL writer.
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


def monitorManifest(input, io):
    manifest_id = _text(input, "manifestId")
    site_id = _text(input, "siteId")
    checked_key = _text(input, "checkedKey")
    if not manifest_id or not site_id or not checked_key:
        return {"ok": False, "reason": "missing_input"}

    raw = io.blobGet(checked_key)
    if raw is None:
        return {"ok": False, "reason": "checked_missing"}
    try:
        checked = json.loads(raw)
    except ValueError:
        return {"ok": False, "reason": "invalid_json"}

    site_code = str(checked.get("siteCode") or "")
    carrier_id = str(checked.get("carrierId") or "")
    carrier_email = str(checked.get("carrierEmail") or "")
    carrier_code = str(checked.get("carrierCode") or "")
    reference = str(checked.get("reference") or "")
    waste_class = str(checked.get("wasteClass") or "")
    weight_kg = int(checked.get("weightKg") or 0)
    accepted_kg = int(checked.get("acceptedKg") or 0)
    rejected_kg = int(checked.get("rejectedKg") or 0)
    decision = str(checked.get("decision") or "rejected")
    reason = str(checked.get("reason") or "")
    price_cents = int(checked.get("priceCentsPerKg") or 0)

    ticket_no = ""
    gate = ""
    levy_cents = 0
    if accepted_kg > 0:
        reply = io.remote("LandfillGate", "issueTicket", {
            "siteCode": site_code,
            "wasteClass": waste_class,
            "acceptedKg": accepted_kg,
        })
        status = int((reply or {}).get("status") or 0)
        body = (reply or {}).get("body") or {}
        if status != 200 or not body:
            raise RuntimeError("LandfillGate answered " + str(status))
        ticket_no = str(body.get("ticketNo") or "")
        gate = str(body.get("gate") or "")
        levy_cents = int(body.get("levyCents") or 0)
        if not ticket_no:
            raise RuntimeError("LandfillGate issued no ticket")

    state = decision
    if state not in ("accepted", "partial", "rejected"):
        state = "rejected"
    base_fee_cents = accepted_kg * price_cents
    fee_cents = base_fee_cents + levy_cents
    now = datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
    ticket_key = "tickets/" + manifest_id + ".json"
    csv_key = "tickets/" + manifest_id + ".csv"

    ticket = {
        "manifestId": manifest_id,
        "siteId": site_id,
        "siteCode": site_code,
        "carrierId": carrier_id,
        "carrierEmail": carrier_email,
        "carrierCode": carrier_code,
        "reference": reference,
        "wasteClass": waste_class,
        "weightKg": weight_kg,
        "acceptedKg": accepted_kg,
        "rejectedKg": rejected_kg,
        "state": state,
        "reason": reason,
        "ticketNo": ticket_no,
        "gate": gate,
        "levyCents": levy_cents,
        "baseFeeCents": base_fee_cents,
        "feeCents": fee_cents,
    }
    io.blobPut(ticket_key, json.dumps(ticket, separators=(",", ":")), "application/json")

    sink = StringIO()
    writer = csv.writer(sink, lineterminator="\n")
    writer.writerow([
        "manifestId", "siteCode", "carrierCode", "reference", "wasteClass",
        "weightKg", "acceptedKg", "rejectedKg", "state", "reason",
        "ticketNo", "gate", "levyCents", "baseFeeCents", "feeCents",
    ])
    writer.writerow([
        manifest_id, site_code, carrier_code, reference, waste_class,
        weight_kg, accepted_kg, rejected_kg, state, reason,
        ticket_no, gate, levy_cents, base_fee_cents, fee_cents,
    ])
    io.blobPut(csv_key, sink.getvalue(), "text/csv")

    io.olapAppend("EcoMetric", {
        "id": "em-" + manifest_id,
        "manifestId": manifest_id,
        "siteId": site_id,
        "siteCode": site_code,
        "carrierCode": carrier_code,
        "reference": reference,
        "wasteClass": waste_class,
        "weightKg": weight_kg,
        "acceptedKg": accepted_kg,
        "rejectedKg": rejected_kg,
        "state": state,
        "ticketNo": ticket_no,
        "feeCents": fee_cents,
        "recordedAt": now,
    }, {"idempotencyKey": "waste:" + manifest_id})

    io.queuePublish("ticket_ready", {
        "manifestId": manifest_id,
        "siteId": site_id,
        "siteCode": site_code,
        "carrierId": carrier_id,
        "carrierEmail": carrier_email,
        "carrierCode": carrier_code,
        "reference": reference,
        "wasteClass": waste_class,
        "weightKg": weight_kg,
        "acceptedKg": accepted_kg,
        "rejectedKg": rejected_kg,
        "state": state,
        "reason": reason,
        "ticketNo": ticket_no,
        "gate": gate,
        "levyCents": levy_cents,
        "feeCents": fee_cents,
        "checkedKey": checked_key,
        "ticketKey": ticket_key,
        "csvKey": csv_key,
    })
    return {
        "ok": True,
        "manifestId": manifest_id,
        "state": state,
        "acceptedKg": accepted_kg,
        "feeCents": fee_cents,
    }

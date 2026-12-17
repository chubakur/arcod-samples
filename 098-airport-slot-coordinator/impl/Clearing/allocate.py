# Turns the capacity check into an allocation. Accepted slots are confirmed
# with the external SlotATC service via io.remote; the fee, priority score,
# allocation JSON/CSV and ClickHouse SlotMetric are produced here and
# allocation_ready wakes the Node SQL writer.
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


def allocate(input, io):
    request_id = _text(input, "requestId")
    season_id = _text(input, "seasonId")
    checked_key = _text(input, "checkedKey")
    if not request_id or not season_id or not checked_key:
        return {"ok": False, "reason": "missing_input"}

    raw = io.blobGet(checked_key)
    if raw is None:
        return {"ok": False, "reason": "checked_missing"}
    try:
        checked = json.loads(raw)
    except ValueError:
        return {"ok": False, "reason": "invalid_json"}

    airport_id = _text(input, "airportId", str(checked.get("airportId") or ""))
    airport_code = _text(input, "airportCode", str(checked.get("airportCode") or ""))
    airline_id = _text(input, "airlineId", str(checked.get("airlineId") or ""))
    airline_email = _text(input, "airlineEmail", str(checked.get("airlineEmail") or ""))
    airline_code = _text(input, "airlineCode", str(checked.get("airlineCode") or ""))
    flight_number = _text(input, "flightNumber", str(checked.get("flightNumber") or ""))
    hour = _int(input, "hour", checked.get("hour") or 0)
    requested_slots = _int(input, "requestedSlots", checked.get("requestedSlots") or 0)
    granted_slots = _int(input, "grantedSlots", checked.get("grantedSlots") or 0)
    decision = _text(input, "decision", str(checked.get("decision") or "waitlisted"))
    reason = _text(input, "reason", str(checked.get("reason") or ""))
    priority = _text(input, "priority", str(checked.get("priority") or "new"))

    runway = ""
    slot_code = ""
    charge_cents = 0
    if decision in ("accepted", "partial") and granted_slots > 0:
        reply = io.remote("SlotATC", "confirm", {
            "airportCode": airport_code,
            "hour": hour,
            "slots": granted_slots,
        })
        status = int((reply or {}).get("status") or 0)
        body = (reply or {}).get("body") or {}
        if status != 200 or not body:
            raise RuntimeError("SlotATC answered " + str(status))
        confirmed = int(body.get("confirmedSlots") or 0)
        if confirmed < 1:
            raise RuntimeError("SlotATC confirmed no slots")
        if confirmed < granted_slots:
            granted_slots = confirmed
        runway = str(body.get("runway") or "")
        slot_code = str(body.get("slotCode") or "")
        charge_cents = int(body.get("chargeCents") or 0)
        if granted_slots <= 0:
            allocation_status = "waitlisted"
        elif granted_slots < requested_slots:
            allocation_status = "partial"
        else:
            allocation_status = "allocated"
    else:
        allocation_status = "waitlisted" if decision == "waitlisted" else "rejected"

    priority_score = (100 if priority == "grandfather" else 50) + granted_slots * 10
    now = datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
    allocation_key = "allocations/" + request_id + ".json"
    csv_key = "allocations/" + request_id + ".csv"
    allocation = {
        "allocationId": "al-" + request_id,
        "requestId": request_id,
        "seasonId": season_id,
        "airportId": airport_id,
        "airportCode": airport_code,
        "airlineId": airline_id,
        "airlineEmail": airline_email,
        "airlineCode": airline_code,
        "flightNumber": flight_number,
        "hour": hour,
        "requestedSlots": requested_slots,
        "grantedSlots": granted_slots,
        "allocationStatus": allocation_status,
        "priority": priority,
        "reason": reason,
        "runway": runway,
        "slotCode": slot_code,
        "chargeCents": charge_cents,
        "priorityScore": priority_score,
    }
    io.blobPut(allocation_key, json.dumps(allocation, separators=(",", ":")), "application/json")

    sink = StringIO()
    writer = csv.writer(sink, lineterminator="\n")
    writer.writerow([
        "requestId", "seasonId", "airportCode", "airlineCode", "flightNumber",
        "hour", "requestedSlots", "grantedSlots", "allocationStatus",
        "priority", "runway", "slotCode", "chargeCents", "priorityScore",
    ])
    writer.writerow([
        request_id, season_id, airport_code, airline_code, flight_number,
        hour, requested_slots, granted_slots, allocation_status,
        priority, runway, slot_code, charge_cents, priority_score,
    ])
    io.blobPut(csv_key, sink.getvalue(), "text/csv")

    io.olapAppend("SlotMetric", {
        "id": "sm-" + request_id,
        "requestId": request_id,
        "seasonId": season_id,
        "airportCode": airport_code,
        "airlineCode": airline_code,
        "flightNumber": flight_number,
        "hour": hour,
        "requestedSlots": requested_slots,
        "grantedSlots": granted_slots,
        "allocationStatus": allocation_status,
        "priority": priority,
        "runway": runway,
        "slotCode": slot_code,
        "chargeCents": charge_cents,
        "recordedAt": now,
    }, {"idempotencyKey": "slot:" + request_id})

    io.queuePublish("allocation_ready", {
        "requestId": request_id,
        "seasonId": season_id,
        "airportId": airport_id,
        "airportCode": airport_code,
        "airlineId": airline_id,
        "airlineEmail": airline_email,
        "airlineCode": airline_code,
        "flightNumber": flight_number,
        "hour": hour,
        "requestedSlots": requested_slots,
        "grantedSlots": granted_slots,
        "allocationStatus": allocation_status,
        "priority": priority,
        "reason": reason,
        "runway": runway,
        "slotCode": slot_code,
        "chargeCents": charge_cents,
        "priorityScore": priority_score,
        "checkedKey": checked_key,
        "allocationKey": allocation_key,
        "csvKey": csv_key,
    })
    return {
        "ok": True,
        "requestId": request_id,
        "allocationStatus": allocation_status,
        "grantedSlots": granted_slots,
        "chargeCents": charge_cents,
    }

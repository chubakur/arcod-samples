# Prices a planned order: reads the plan and the destination zone snapshot,
# asks the external RouteDesk for the fuel index and toll, computes the tariff,
# writes invoices/<id>.csv and priced/<id>.json, appends OrderMetric to
# ClickHouse and publishes order_priced for the Node SQL writer.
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


def priceOrder(input, io):
    order_id = _text(input, "orderId")
    plan_key = _text(input, "planKey")
    if not order_id or not plan_key:
        return {"ok": False, "reason": "missing_input"}
    raw_plan = io.blobGet(plan_key)
    if raw_plan is None:
        return {"ok": False, "reason": "plan_missing"}
    try:
        plan = json.loads(raw_plan)
    except ValueError:
        return {"ok": False, "reason": "invalid_json"}

    number = _text(plan, "number")
    customer_email = _text(plan, "customerEmail")
    pickup_zone = _text(plan, "pickupZone")
    dropoff_zone = _text(plan, "dropoffZone")
    distance_km = _int(plan, "distanceKm")
    weight_kg = _int(plan, "weightKg")
    express = bool(plan.get("express"))
    plan_state = _text(plan, "state", "rejected")
    plan_reason = _text(plan, "reason", "rejected")
    now = datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
    pricing_key = "priced/" + order_id + ".json"
    metric_id = "om-" + order_id

    if plan_state != "approved":
        pricing = {
            "orderId": order_id,
            "number": number,
            "customerEmail": customer_email,
            "zoneCode": dropoff_zone,
            "pickupZone": pickup_zone,
            "dropoffZone": dropoff_zone,
            "distanceKm": distance_km,
            "weightKg": weight_kg,
            "express": express,
            "state": "rejected",
            "reason": plan_reason,
            "quoteNo": "",
            "baseCents": 0,
            "distanceCents": 0,
            "fuelCents": 0,
            "surgeCents": 0,
            "tollCents": 0,
            "taxCents": 0,
            "totalCents": 0,
            "csvKey": "",
            "pricedAt": now,
        }
        io.blobPut(pricing_key, json.dumps(pricing, separators=(",", ":")), "application/json")
        io.olapAppend("OrderMetric", {
            "id": metric_id,
            "orderId": order_id,
            "zoneCode": dropoff_zone,
            "pickupZone": pickup_zone,
            "dropoffZone": dropoff_zone,
            "distanceKm": distance_km,
            "weightKg": weight_kg,
            "totalCents": 0,
            "taxCents": 0,
            "state": "rejected",
            "recordedAt": now,
        }, {"idempotencyKey": "price:" + order_id})
        io.queuePublish("order_priced", {
            "orderId": order_id,
            "pricingKey": pricing_key,
            "state": "rejected",
            "reason": plan_reason,
        })
        return {"ok": True, "orderId": order_id, "state": "rejected", "reason": plan_reason}

    raw_zone = io.blobGet("zones/" + dropoff_zone + ".json")
    if raw_zone is None:
        return {"ok": False, "reason": "zone_manifest_missing"}
    try:
        zone = json.loads(raw_zone)
    except ValueError:
        return {"ok": False, "reason": "zone_manifest_invalid"}

    reply = io.remote("RouteDesk", "quote", {
        "originZone": pickup_zone,
        "destZone": dropoff_zone,
        "distanceKm": distance_km,
        "weightKg": weight_kg,
        "express": express,
    })
    status = int((reply or {}).get("status") or 0)
    body = (reply or {}).get("body") or {}
    if status != 200 or not body:
        raise RuntimeError("RouteDesk answered " + str(status))
    quote_no = _text(body, "quoteNo")
    if not quote_no:
        raise RuntimeError("RouteDesk issued no quoteNo")
    fuel_permille = _int(body, "fuelPermille")
    toll_cents = _int(body, "tollCents")

    base_cents = _int(zone, "baseCents")
    per_km_cents = _int(zone, "perKmCents")
    surge_permille = _int(zone, "surgePermille") if express else 0
    tax_permille = _int(zone, "taxPermille")
    if weight_kg <= 5:
        weight_factor = 1000
    elif weight_kg <= 20:
        weight_factor = 1250
    else:
        weight_factor = 1500
    distance_cents = _round_div(distance_km * per_km_cents * weight_factor, 1000)
    fuel_cents = _round_div((base_cents + distance_cents) * fuel_permille, 1000)
    surge_cents = _round_div((base_cents + distance_cents) * surge_permille, 1000)
    subtotal = base_cents + distance_cents + fuel_cents + surge_cents + toll_cents
    tax_cents = _round_div(subtotal * tax_permille, 1000)
    total_cents = subtotal + tax_cents

    csv_key = "invoices/" + order_id + ".csv"
    sink = StringIO()
    writer = csv.writer(sink, lineterminator="\n")
    writer.writerow([
        "orderId", "number", "customerEmail", "pickupZone", "dropoffZone",
        "distanceKm", "weightKg", "express", "baseCents", "distanceCents",
        "fuelCents", "surgeCents", "tollCents", "taxCents", "totalCents", "quoteNo",
    ])
    writer.writerow([
        order_id, number, customer_email, pickup_zone, dropoff_zone,
        distance_km, weight_kg, "yes" if express else "no", base_cents,
        distance_cents, fuel_cents, surge_cents, toll_cents, tax_cents,
        total_cents, quote_no,
    ])
    io.blobPut(csv_key, sink.getvalue(), "text/csv")

    pricing = {
        "orderId": order_id,
        "number": number,
        "customerEmail": customer_email,
        "zoneCode": dropoff_zone,
        "pickupZone": pickup_zone,
        "dropoffZone": dropoff_zone,
        "distanceKm": distance_km,
        "weightKg": weight_kg,
        "express": express,
        "state": "priced",
        "reason": "",
        "quoteNo": quote_no,
        "baseCents": base_cents,
        "distanceCents": distance_cents,
        "fuelCents": fuel_cents,
        "surgeCents": surge_cents,
        "tollCents": toll_cents,
        "taxCents": tax_cents,
        "totalCents": total_cents,
        "csvKey": csv_key,
        "pricedAt": now,
    }
    io.blobPut(pricing_key, json.dumps(pricing, separators=(",", ":")), "application/json")
    io.olapAppend("OrderMetric", {
        "id": metric_id,
        "orderId": order_id,
        "zoneCode": dropoff_zone,
        "pickupZone": pickup_zone,
        "dropoffZone": dropoff_zone,
        "distanceKm": distance_km,
        "weightKg": weight_kg,
        "totalCents": total_cents,
        "taxCents": tax_cents,
        "state": "priced",
        "recordedAt": now,
    }, {"idempotencyKey": "price:" + order_id})
    io.queuePublish("order_priced", {
        "orderId": order_id,
        "pricingKey": pricing_key,
        "state": "priced",
        "reason": "",
    })
    return {
        "ok": True,
        "orderId": order_id,
        "state": "priced",
        "totalCents": total_cents,
        "quoteNo": quote_no,
    }
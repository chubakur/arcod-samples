# Prices an allocated shipment: reads the allocation, asks the external
# RailCarrier for the per-wagon tariff and surcharge, computes freight,
# surcharge and VAT, writes the waybill CSV and pricing/<id>.json, appends
# ShipmentMetric to ClickHouse and publishes freight_priced for the Node SQL
# writer.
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


def priceShipment(input, io):
    request_id = _text(input, "requestId")
    allocation_key = _text(input, "allocationKey")
    if not request_id or not allocation_key:
        return {"ok": False, "reason": "missing_input"}
    raw_allocation = io.blobGet(allocation_key)
    if raw_allocation is None:
        return {"ok": False, "reason": "allocation_missing"}
    try:
        allocation = json.loads(raw_allocation)
    except ValueError:
        return {"ok": False, "reason": "invalid_json"}

    number = _text(allocation, "number")
    shipper_email = _text(allocation, "shipperEmail")
    shipper_name = _text(allocation, "shipperName")
    cargo = _text(allocation, "cargo")
    route_code = _text(allocation, "routeCode")
    origin_station = _text(allocation, "originStation")
    destination_station = _text(allocation, "destinationStation")
    distance_km = _int(allocation, "distanceKm")
    wagon_type = _text(allocation, "wagonType")
    wagons = _int(allocation, "wagons")
    weight_tons = _int(allocation, "weightTons")
    requested_date = _text(allocation, "requestedDate")
    wagon_nos = allocation.get("wagonNos") or []
    if not isinstance(wagon_nos, list):
        wagon_nos = []
    wagon_nos = [str(w) for w in wagon_nos]
    allocation_state = _text(allocation, "state", "rejected")
    allocation_reason = _text(allocation, "reason", "rejected")
    tons_km = wagons * weight_tons * distance_km
    now = datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
    pricing_key = "pricing/" + request_id + ".json"
    metric_id = "sm-" + request_id

    if allocation_state != "allocated":
        pricing = {
            "requestId": request_id,
            "number": number,
            "shipperEmail": shipper_email,
            "shipperName": shipper_name,
            "cargo": cargo,
            "routeCode": route_code,
            "originStation": origin_station,
            "destinationStation": destination_station,
            "distanceKm": distance_km,
            "wagonType": wagon_type,
            "wagons": wagons,
            "weightTons": weight_tons,
            "requestedDate": requested_date,
            "wagonNos": [],
            "state": "rejected",
            "reason": allocation_reason,
            "freightCents": 0,
            "surchargeCents": 0,
            "vatCents": 0,
            "totalCents": 0,
            "waybillNo": "",
            "rateNo": "",
            "csvKey": "",
            "decidedAt": now,
        }
        io.blobPut(pricing_key, json.dumps(pricing, separators=(",", ":")), "application/json")
        io.olapAppend("ShipmentMetric", {
            "id": metric_id,
            "requestId": request_id,
            "routeCode": route_code,
            "wagonType": wagon_type,
            "wagons": wagons,
            "weightTons": weight_tons,
            "distanceKm": distance_km,
            "tonsKm": tons_km,
            "freightCents": 0,
            "surchargeCents": 0,
            "vatCents": 0,
            "totalCents": 0,
            "state": "rejected",
            "recordedAt": now,
        }, {"idempotencyKey": "price:" + request_id})
        io.queuePublish("freight_priced", {
            "requestId": request_id,
            "pricingKey": pricing_key,
            "state": "rejected",
            "reason": allocation_reason,
        })
        return {"ok": True, "requestId": request_id, "state": "rejected", "reason": allocation_reason}

    reply = io.remote("RailCarrier", "tariff", {
        "routeCode": route_code,
        "distanceKm": distance_km,
        "wagons": wagons,
        "weightTons": weight_tons,
        "wagonType": wagon_type,
        "cargo": cargo,
    })
    status = int((reply or {}).get("status") or 0)
    body = (reply or {}).get("body") or {}
    if status != 200 or not body:
        raise RuntimeError("RailCarrier answered " + str(status))
    rate_no = _text(body, "rateNo")
    if not rate_no:
        raise RuntimeError("RailCarrier issued no rateNo")
    per_wagon_cents = _int(body, "perWagonCents")
    surcharge_bps = _int(body, "surchargeBps")
    if per_wagon_cents < 1:
        raise RuntimeError("RailCarrier issued a zero tariff")

    freight_cents = per_wagon_cents * wagons
    surcharge_cents = _round_div(freight_cents * surcharge_bps, 10000)
    subtotal_cents = freight_cents + surcharge_cents
    vat_cents = _round_div(subtotal_cents * 200, 1000)
    total_cents = subtotal_cents + vat_cents
    waybill_no = "WB-" + number

    csv_key = "waybills/" + request_id + ".csv"
    sink = StringIO()
    writer = csv.writer(sink, lineterminator="\n")
    writer.writerow([
        "requestId", "number", "waybillNo", "shipperEmail", "routeCode",
        "originStation", "destinationStation", "distanceKm", "wagonType",
        "wagons", "weightTons", "wagonNos", "freightCents", "surchargeCents",
        "vatCents", "totalCents", "rateNo",
    ])
    writer.writerow([
        request_id, number, waybill_no, shipper_email, route_code,
        origin_station, destination_station, distance_km, wagon_type,
        wagons, weight_tons, "|".join(wagon_nos), freight_cents,
        surcharge_cents, vat_cents, total_cents, rate_no,
    ])
    io.blobPut(csv_key, sink.getvalue(), "text/csv")

    pricing = {
        "requestId": request_id,
        "number": number,
        "shipperEmail": shipper_email,
        "shipperName": shipper_name,
        "cargo": cargo,
        "routeCode": route_code,
        "originStation": origin_station,
        "destinationStation": destination_station,
        "distanceKm": distance_km,
        "wagonType": wagon_type,
        "wagons": wagons,
        "weightTons": weight_tons,
        "requestedDate": requested_date,
        "wagonNos": wagon_nos,
        "state": "invoiced",
        "reason": "",
        "freightCents": freight_cents,
        "surchargeCents": surcharge_cents,
        "vatCents": vat_cents,
        "totalCents": total_cents,
        "waybillNo": waybill_no,
        "rateNo": rate_no,
        "csvKey": csv_key,
        "decidedAt": now,
    }
    io.blobPut(pricing_key, json.dumps(pricing, separators=(",", ":")), "application/json")
    io.olapAppend("ShipmentMetric", {
        "id": metric_id,
        "requestId": request_id,
        "routeCode": route_code,
        "wagonType": wagon_type,
        "wagons": wagons,
        "weightTons": weight_tons,
        "distanceKm": distance_km,
        "tonsKm": tons_km,
        "freightCents": freight_cents,
        "surchargeCents": surcharge_cents,
        "vatCents": vat_cents,
        "totalCents": total_cents,
        "state": "invoiced",
        "recordedAt": now,
    }, {"idempotencyKey": "price:" + request_id})
    io.queuePublish("freight_priced", {
        "requestId": request_id,
        "pricingKey": pricing_key,
        "state": "invoiced",
        "reason": "",
    })
    return {
        "ok": True,
        "requestId": request_id,
        "state": "invoiced",
        "totalCents": total_cents,
        "waybillNo": waybill_no,
    }

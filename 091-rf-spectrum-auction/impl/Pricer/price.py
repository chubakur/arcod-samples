# The pricer owns no table. It reads the guard's checked lots, picks the
# highest valid bid and charges max(reserve, second-highest valid bid) as a
# second-price clearing, or the reserve when only one bid is valid. The bid is
# a 5-year licence fee; annualFeeCents is the even split for the register.
import csv
import json
from io import StringIO


def price(input, io):
    auction_id = str(input.get("auctionId") or "")
    snapshot_key = str(input.get("snapshotKey") or "")
    checked_key = str(input.get("checkedKey") or "")
    if not auction_id or not snapshot_key or not checked_key:
        return {"ok": False, "reason": "missing_input"}

    snap_raw = io.blobGet(snapshot_key)
    checked_raw = io.blobGet(checked_key)
    if snap_raw is None or checked_raw is None:
        return {"ok": False, "reason": "object_missing"}
    try:
        snapshot = json.loads(snap_raw)
        checked = json.loads(checked_raw)
    except ValueError:
        return {"ok": False, "reason": "invalid_json"}

    term_years = 5
    doc = {
        "auctionId": auction_id,
        "region": str(snapshot.get("region") or ""),
        "termYears": term_years,
        "lots": [],
        "awards": [],
        "licenseCount": 0,
        "totalCents": 0,
    }

    for lot in checked.get("lots") or []:
        lot_id = str(lot.get("lotId") or "")
        block_code = str(lot.get("blockCode") or "")
        reserve = int(lot.get("reserveCents") or 0)
        valid = list(lot.get("validBids") or [])
        rejected = list(lot.get("rejectedBids") or [])
        valid.sort(key=lambda b: (-int(b.get("amountCents") or 0), str(b.get("bidder") or ""), str(b.get("bidId") or "")))
        row = {
            "lotId": lot_id,
            "blockCode": block_code,
            "lowMhz": int(lot.get("lowMhz") or 0),
            "highMhz": int(lot.get("highMhz") or 0),
            "reserveCents": reserve,
            "state": "unsold",
            "winnerBidId": "",
            "bidder": "",
            "bidderEmail": "",
            "clearingCents": 0,
            "annualFeeCents": 0,
            "validCount": len(valid),
            "disqualified": len(rejected),
            "rejected": rejected,
        }
        if valid:
            winner = valid[0]
            winner_amount = int(winner.get("amountCents") or 0)
            if len(valid) > 1:
                second_amount = int(valid[1].get("amountCents") or 0)
                clearing = max(reserve, second_amount)
            else:
                clearing = reserve
            if clearing > winner_amount:
                clearing = winner_amount
            row["state"] = "awarded"
            row["winnerBidId"] = str(winner.get("bidId") or "")
            row["bidder"] = str(winner.get("bidder") or "")
            row["bidderEmail"] = str(winner.get("bidderEmail") or "").lower()
            row["clearingCents"] = clearing
            row["annualFeeCents"] = clearing // term_years
            doc["awards"].append({
                "lotId": lot_id,
                "blockCode": block_code,
                "bidder": row["bidder"],
                "bidderEmail": row["bidderEmail"],
                "clearingCents": clearing,
                "annualFeeCents": row["annualFeeCents"],
            })
            doc["licenseCount"] += 1
            doc["totalCents"] += clearing
        doc["lots"].append(row)

    json_key = "clearing/" + auction_id + ".json"
    csv_key = "clearing/" + auction_id + ".csv"
    io.blobPut(json_key, json.dumps(doc, separators=(",", ":")), "application/json")

    sink = StringIO()
    writer = csv.writer(sink, lineterminator="\n")
    writer.writerow(["lotId", "blockCode", "state", "winner", "clearingCents", "annualFeeCents"])
    for row in doc["lots"]:
        writer.writerow([
            row["lotId"],
            row["blockCode"],
            row["state"],
            row["bidder"],
            row["clearingCents"],
            row["annualFeeCents"],
        ])
    io.blobPut(csv_key, sink.getvalue(), "text/csv")

    io.queuePublish("auction_priced", {
        "auctionId": auction_id,
        "clearingKey": json_key,
        "csvKey": csv_key,
        "licenseCount": doc["licenseCount"],
        "totalCents": doc["totalCents"],
    })
    return {"ok": True, "licenseCount": doc["licenseCount"], "totalCents": doc["totalCents"]}

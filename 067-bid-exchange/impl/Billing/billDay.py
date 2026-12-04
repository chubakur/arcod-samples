# The day snapshot is NDJSON in S3; this job groups it by advertiser and
# campaign, writes the advertiser's CSV and publishes the rows Node persists.
# A retry sees no invoice yet (Node writes it after this message) and produces
# the same numbers, which the (advertiserId, day) guard then deduplicates.
import json


def billDay(input, io):
    day = str(input.get("day") or "").strip()
    snapshot_key = str(input.get("snapshotKey") or "").strip()
    if not day or not snapshot_key:
        return {"skipped": True}

    text = io.blobGet(snapshot_key)
    if not text:
        return {"skipped": True, "reason": "snapshot missing"}

    groups = {}
    rows = 0
    for raw in text.splitlines():
        raw = raw.strip()
        if not raw:
            continue
        try:
            row = json.loads(raw)
        except Exception:
            continue
        campaign_id = str(row.get("campaignId") or "")
        advertiser_id = str(row.get("advertiserId") or "")
        if not campaign_id or not advertiser_id:
            continue
        rows += 1
        key = (advertiser_id, campaign_id)
        group = groups.get(key)
        if group is None:
            group = {
                "advertiserEmail": str(row.get("advertiserEmail") or ""),
                "campaignName": str(row.get("campaignName") or ""),
                "impressions": 0,
                "clicks": 0,
                "totalCents": 0,
            }
            groups[key] = group
        group["impressions"] += 1
        if row.get("clicked"):
            group["clicks"] += 1
        group["totalCents"] += int(row.get("priceCents") or 0)

    by_advertiser = {}
    for (advertiser_id, campaign_id), group in groups.items():
        by_advertiser.setdefault(advertiser_id, []).append((campaign_id, group))

    issued = 0
    for advertiser_id, entries in by_advertiser.items():
        entries.sort(key=lambda entry: entry[1]["campaignName"])
        email = entries[0][1]["advertiserEmail"] or "advertiser@bid-exchange.test"
        impressions = sum(entry[1]["impressions"] for entry in entries)
        clicks = sum(entry[1]["clicks"] for entry in entries)
        total = sum(entry[1]["totalCents"] for entry in entries)

        lines = []
        csv_lines = ["campaignId,campaignName,impressions,clicks,totalCents"]
        for campaign_id, group in entries:
            lines.append({
                "campaignId": campaign_id,
                "campaignName": group["campaignName"],
                "impressions": group["impressions"],
                "clicks": group["clicks"],
                "totalCents": group["totalCents"],
            })
            safe_name = group["campaignName"].replace('"', '""')
            csv_lines.append(",".join([
                campaign_id,
                '"' + safe_name + '"',
                str(group["impressions"]),
                str(group["clicks"]),
                str(group["totalCents"]),
            ]))

        csv_key = "invoices/" + day + "/" + advertiser_id + ".csv"
        io.blobPut(csv_key, "\n".join(csv_lines) + "\n", "text/csv")
        invoice_id = io.new()
        io.publish("invoice_computed", {
            "invoiceId": invoice_id,
            "advertiserId": advertiser_id,
            "advertiserEmail": email,
            "day": day,
            "impressions": impressions,
            "clicks": clicks,
            "totalCents": total,
            "csvKey": csv_key,
            "lines": lines,
        })
        issued += 1

    return {"day": day, "invoices": issued, "campaigns": len(groups), "rows": rows}

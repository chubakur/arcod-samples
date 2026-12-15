# Antifraud consumer. State is Redis only: the last impression time per
# auction, per-IP daily velocity and per-user daily clicks. Four rules:
# suspicious_ua, ip_farm (third event from one IP in a day), fast_click
# (click within 500 ms of the stored impression) and behavior_anomaly
# (third click by one user in a day). The verdict goes back on the queue.
from datetime import datetime, timezone

BOT_UA = ("bot", "crawler", "spider", "curl", "python", "headless", "phantom", "wget")


def _parse_time(value):
    text = str(value or "").strip()
    if not text:
        return None
    if text.endswith("Z"):
        text = text[:-1] + "+00:00"
    try:
        parsed = datetime.fromisoformat(text)
    except Exception:
        return None
    if parsed.tzinfo is None:
        parsed = parsed.replace(tzinfo=timezone.utc)
    return parsed


def screen(input, io):
    event_id = str(input.get("eventId") or "").strip()
    auction_id = str(input.get("auctionId") or "").strip()
    campaign_id = str(input.get("campaignId") or "").strip()
    advertiser_id = str(input.get("advertiserId") or "").strip()
    kind = str(input.get("kind") or "").strip().lower()
    user_id = str(input.get("userId") or "").strip()
    price_cents = int(input.get("priceCents") or 0)
    ip = str(input.get("ip") or "").strip()
    user_agent = str(input.get("userAgent") or "").strip()
    occurred_at = str(input.get("occurredAt") or "").strip()
    day = str(input.get("day") or "").strip()
    if not event_id or not auction_id or not day:
        return {"ok": False, "reason": "missing_input"}

    reasons = []
    lowered = user_agent.lower()
    if len(user_agent) < 8 or any(marker in lowered for marker in BOT_UA):
        reasons.append("suspicious_ua")

    ip_hits = io.counter("fraud:ip:" + ip + ":" + day, 1, 86400)
    if int(ip_hits or 0) > 2:
        reasons.append("ip_farm")

    if kind == "impression":
        if occurred_at:
            io.set("fraud:imp:" + auction_id, occurred_at)
    elif kind == "click":
        shown = io.get("fraud:imp:" + auction_id)
        shown_at = _parse_time(shown) if shown else None
        clicked_at = _parse_time(occurred_at)
        if shown_at is not None and clicked_at is not None:
            delta_ms = (clicked_at - shown_at).total_seconds() * 1000.0
            if delta_ms < 500.0:
                reasons.append("fast_click")
        click_hits = io.counter("fraud:clicks:" + user_id + ":" + day, 1, 86400)
        if int(click_hits or 0) > 2:
            reasons.append("behavior_anomaly")

    valid = 1 if len(reasons) == 0 else 0
    reason_text = ",".join(reasons)
    io.queuePublish("event_verdict", {
        "eventId": event_id,
        "auctionId": auction_id,
        "campaignId": campaign_id,
        "advertiserId": advertiser_id,
        "kind": kind,
        "userId": user_id,
        "priceCents": price_cents,
        "valid": valid,
        "reasons": reason_text,
        "day": day,
    })
    return {"ok": True, "valid": valid, "reasons": reason_text}

# The digest is computed from the raw archive, not from ClickHouse: it is a
# second, independent read of the same bytes the Go normalizer saw, and it
# survives an OLAP outage. Python owns no table.
import json


def digest(input, io):
    tenant_id = str(input.get("tenantId") or "").strip()
    batch_id = str(input.get("batchId") or "").strip()
    raw_key = str(input.get("rawKey") or "").strip()
    at = str(input.get("at") or "").strip()
    if not tenant_id or not batch_id or not raw_key:
        return {"skipped": True}

    text = io.blobGet(raw_key)
    if not text:
        return {"skipped": True, "reason": "raw batch missing"}

    bot_markers = ("bot", "crawler", "spider", "headless", "curl", "wget", "python-requests", "httpclient")
    names = {}
    actors = set()
    bots = 0
    total = 0
    for line in text.splitlines():
        line = line.strip()
        if not line:
            continue
        try:
            event = json.loads(line)
        except Exception:
            continue
        total += 1
        name = str(event.get("name") or "")
        names[name] = names.get(name, 0) + 1
        actor = str(event.get("actorId") or "")
        if actor:
            actors.add(actor)
        agent = str(event.get("userAgent") or "").lower()
        if any(marker in agent for marker in bot_markers):
            bots += 1

    top_event = ""
    if names:
        top_event = sorted(names.items(), key=lambda item: (-item[1], item[0]))[0][0]
    bot_share = 0.0
    if total > 0:
        bot_share = float(bots) / float(total)

    key = "digest/" + tenant_id + "/" + batch_id + ".json"
    report = {
        "tenantId": tenant_id,
        "batchId": batch_id,
        "events": total,
        "actors": len(actors),
        "bots": bots,
        "botShare": bot_share,
        "topEvent": top_event,
        "at": at,
    }
    io.blobPut(key, json.dumps(report, separators=(",", ":")), "application/json")
    io.counter("lake:digests", 1)
    io.set("lake:last-digest:" + tenant_id, batch_id)
    io.publish("digest_ready", {
        "tenantId": tenant_id,
        "batchId": batch_id,
        "key": key,
        "events": total,
        "actors": len(actors),
        "bots": bots,
        "botShare": bot_share,
        "topEvent": top_event,
        "at": at,
    })
    return {"ok": True, "key": key, "events": total, "actors": len(actors), "bots": bots}

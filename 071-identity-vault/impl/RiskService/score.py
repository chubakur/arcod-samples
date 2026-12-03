import json


def _breaches(io, email):
    try:
        answer = io.remote("LeakApi", "check", {"email": email})
    except Exception:
        return 0
    body = answer.get("body") if isinstance(answer, dict) else None
    if isinstance(body, str):
        try:
            body = json.loads(body)
        except Exception:
            body = None
    if isinstance(body, dict):
        try:
            return int(body.get("breaches") or 0)
        except Exception:
            return 0
    return 0


def score(input, io):
    user_id = str(input.get("userId") or "")
    session_id = str(input.get("sessionId") or "")
    email = str(input.get("email") or "")
    ip = str(input.get("ip") or "unknown")
    outcome = str(input.get("outcome") or "ok")
    at = str(input.get("at") or "")

    # Two windows: one address and one account. The counters live at the raw
    # keys the Node and Go kits move too (B174).
    ip_hits = io.counter("risk:ip:" + ip, 1)
    user_hits = io.counter("risk:user:" + user_id, 1)
    breaches = _breaches(io, email) if email else 0

    points = 10 + int(ip_hits) * 12 + int(user_hits) * 4 + breaches * 20
    if outcome == "failed":
        points += 25
    points = min(100, points)

    # An append-only chain: every verdict names the one before it, so a
    # rewritten score breaks the next link.
    previous = io.get("risk:chain:last") or "genesis"
    link = io.digest("sha256", str(previous) + "|" + user_id + "|" + str(points) + "|" + at)
    io.set("risk:chain:last", link)
    io.set("risk:last:" + user_id, str(points))
    if points >= 70:
        io.set("risk:high:last", user_id)

    io.queuePublish("risk_scored", {
        "userId": user_id,
        "sessionId": session_id,
        "email": email,
        "score": points,
        "at": at,
        "chain": link,
    })
    return {"score": points, "chain": link}

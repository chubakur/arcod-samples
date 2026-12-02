# The slug is the only unique key. The token hash arrives already salted from
# the API: the ledger never sees the token itself.
def registerService(input, io):
    name = str(input.get("name") or "").strip()
    slug = str(input.get("slug") or "").strip().lower()
    team = str(input.get("team") or "").strip()
    oncall = str(input.get("oncallEmail") or "").strip()
    token_hash = str(input.get("tokenHash") or "").strip()
    try:
        tier = int(input.get("tier"))
    except (TypeError, ValueError):
        raise ArcError("Invalid")
    if not name or not slug or not token_hash or tier < 1 or tier > 3:
        raise ArcError("Invalid")
    found = io.find("ServiceRec", {"where": {"slug": slug}, "limit": 1})
    if found["items"]:
        raise ArcError("Conflict")
    row = io.insert("ServiceRec", {
        "id": io.new(),
        "name": name,
        "slug": slug,
        "tier": tier,
        "team": team,
        "oncallEmail": oncall,
        "tokenHash": token_hash,
        "createdAt": now(),
    })
    return {
        "id": row["id"],
        "name": row["name"],
        "slug": row["slug"],
        "tier": row["tier"],
        "team": row["team"],
        "oncallEmail": row["oncallEmail"],
        "createdAt": row["createdAt"],
    }

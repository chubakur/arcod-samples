def serviceBySlug(input, io):
    slug = str(input.get("slug") or "").strip().lower()
    if not slug:
        raise ArcError("NotFound")
    found = io.find("ServiceRec", {"where": {"slug": slug}, "limit": 1})
    if not found["items"]:
        raise ArcError("NotFound")
    return found["items"][0]

def holdings(input, io):
    batch_id = str(input.get("batchId") or "").strip()
    if io.fetch("Batch", batch_id) is None:
        raise ArcError("NotFound")
    page = io.find("Holding", {
        "where": {"batchId": batch_id},
        "order": "id asc",
        "limit": 500,
    })
    total = 0
    for item in page["items"]:
        total += int(item.get("quantity") or 0)
    return {"batchId": batch_id, "items": page["items"], "total": total}

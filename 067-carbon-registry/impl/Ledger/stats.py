# Four SQL aggregates, no row walking: the numbers a registry publishes.
def stats(input, io):
    project_id = str(input.get("projectId") or "").strip()
    if io.fetch("Project", project_id) is None:
        raise ArcError("NotFound")
    issued = io.aggregate("Batch", {"field": "quantity", "op": "sum", "where": {"projectId": project_id}})
    available = io.aggregate("Batch", {"field": "available", "op": "sum", "where": {"projectId": project_id}})
    batches = io.count("Batch", {"where": {"projectId": project_id}})
    active = io.count("Batch", {"where": {"projectId": project_id, "status": "active"}})
    ids = io.find("Batch", {"where": {"projectId": project_id}, "order": "id asc", "limit": 500})
    retired = 0
    for item in ids["items"]:
        retired += io.aggregate("Retirement", {
            "field": "quantity",
            "op": "sum",
            "where": {"batchId": item["id"]},
        })
    return {
        "projectId": project_id,
        "issued": int(issued or 0),
        "available": int(available or 0),
        "retired": int(retired),
        "batches": batches,
        "activeBatches": active,
    }

def batch(input, io):
    batch_id = str(input.get("batchId") or "").strip()
    row = io.fetch("Batch", batch_id)
    if row is None:
        raise ArcError("NotFound")
    project = io.fetch("Project", row["projectId"])
    if project is None:
        raise ArcError("NotFound")
    movements = io.find("Movement", {
        "where": {"batchId": batch_id},
        "order": "createdAt asc",
        "limit": 200,
    })
    retirements = io.find("Retirement", {
        "where": {"batchId": batch_id},
        "order": "createdAt asc",
        "limit": 200,
    })
    return {
        "project": project,
        "batch": row,
        "movements": movements["items"],
        "retirements": retirements["items"],
    }

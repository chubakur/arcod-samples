# The serial block is allocated from the project's high-water mark, so two
# batches of one project never share a serial. The unique tuple on
# (projectId, vintage, serialStart) is the second line of defence.
def issueBatch(input, io):
    project_id = str(input.get("projectId") or "").strip()
    holder = str(input.get("holder") or "").strip()
    try:
        vintage = int(input.get("vintage"))
        quantity = int(input.get("quantity"))
    except (TypeError, ValueError):
        raise ArcError("Invalid")
    if not project_id or not holder or quantity < 1 or quantity > 1000000:
        raise ArcError("Invalid")
    if vintage < 1990 or vintage > 2100:
        raise ArcError("Invalid")
    row = io.fetch("Project", project_id)
    if row is None:
        raise ArcError("NotFound")
    last = io.aggregate("Batch", {"field": "serialEnd", "op": "max", "where": {"projectId": project_id}})
    start = 1 if last is None else int(last) + 1
    batch = io.insert("Batch", {
        "id": io.new(),
        "projectId": project_id,
        "vintage": vintage,
        "quantity": quantity,
        "available": quantity,
        "serialStart": start,
        "serialEnd": start + quantity - 1,
        "status": "pending",
        "attestationKey": "",
        "verdict": "",
        "reason": "",
        "createdAt": now(),
        "activatedAt": None,
    })
    # The issuer starts with the whole block in its own holding, so every
    # later transfer is a move between two rows, never a special case.
    io.insert("Holding", {
        "id": io.new(),
        "batchId": batch["id"],
        "holder": holder,
        "quantity": quantity,
        "updatedAt": now(),
    })
    return batch

# Two conditional writes: the source balance is decremented only if it still
# covers the quantity, so two racing transfers cannot overdraw one holding.
def transfer(input, io):
    batch_id = str(input.get("batchId") or "").strip()
    from_holder = str(input.get("fromHolder") or "").strip()
    to_holder = str(input.get("toHolder") or "").strip()
    note = str(input.get("note") or "").strip()
    try:
        quantity = int(input.get("quantity"))
    except (TypeError, ValueError):
        raise ArcError("Invalid")
    if not batch_id or not from_holder or not to_holder or from_holder == to_holder or quantity < 1:
        raise ArcError("Invalid")
    batch = io.fetch("Batch", batch_id)
    if batch is None:
        raise ArcError("NotFound")
    if batch["status"] != "active":
        raise ArcError("Conflict")

    moved = io.updateWhere("Holding", {
        "batchId": batch_id,
        "holder": from_holder,
        "quantity": {"gte": quantity},
    }, {"quantity": {"dec": quantity}, "updatedAt": now()})
    if moved["updated"] == 0:
        raise ArcError("Conflict")

    target = io.find("Holding", {
        "where": {"batchId": batch_id, "holder": to_holder},
        "order": "id asc",
        "limit": 1,
    })
    if target["items"]:
        io.updateWhere("Holding", {"id": target["items"][0]["id"]}, {
            "quantity": {"inc": quantity},
            "updatedAt": now(),
        })
    else:
        io.insert("Holding", {
            "id": io.new(),
            "batchId": batch_id,
            "holder": to_holder,
            "quantity": quantity,
            "updatedAt": now(),
        })

    return io.insert("Movement", {
        "id": io.new(),
        "batchId": batch_id,
        "kind": "transfer",
        "fromHolder": from_holder,
        "toHolder": to_holder,
        "quantity": quantity,
        "note": note,
        "createdAt": now(),
    })

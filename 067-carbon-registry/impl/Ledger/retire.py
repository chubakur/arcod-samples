# Retirement is the integrity point of a carbon registry: the same tonne may
# not be retired twice. The conditional decrement on "available" is the
# ledger's guard; the holdings decrement is the second, cosmetic one.
def retire(input, io):
    batch_id = str(input.get("batchId") or "").strip()
    holder = str(input.get("holder") or "").strip()
    beneficiary = str(input.get("beneficiary") or "").strip()
    note = str(input.get("note") or "").strip()
    try:
        quantity = int(input.get("quantity"))
    except (TypeError, ValueError):
        raise ArcError("Invalid")
    if not batch_id or not holder or not beneficiary or quantity < 1:
        raise ArcError("Invalid")

    # Two conditional writes with a compensation: the holder's balance goes
    # first, the batch's "available" second. There is no cross-entity
    # transaction in the kit, so a failed second step puts the first back.
    held = io.updateWhere("Holding", {
        "batchId": batch_id,
        "holder": holder,
        "quantity": {"gte": quantity},
    }, {"quantity": {"dec": quantity}, "updatedAt": now()})
    if held["updated"] == 0:
        if io.fetch("Batch", batch_id) is None:
            raise ArcError("NotFound")
        raise ArcError("Conflict")

    moved = io.updateWhere("Batch", {
        "id": batch_id,
        "status": "active",
        "available": {"gte": quantity},
    }, {"available": {"dec": quantity}})
    if moved["updated"] == 0:
        io.updateWhere("Holding", {
            "batchId": batch_id,
            "holder": holder,
        }, {"quantity": {"inc": quantity}, "updatedAt": now()})
        raise ArcError("Conflict")

    row = io.fetch("Batch", batch_id)
    if row is not None and int(row["available"]) == 0:
        io.update("Batch", batch_id, {"status": "retired"})

    return io.insert("Retirement", {
        "id": io.new(),
        "batchId": batch_id,
        "beneficiary": beneficiary,
        "quantity": quantity,
        "note": note,
        "certificateKey": "",
        "createdAt": now(),
    })

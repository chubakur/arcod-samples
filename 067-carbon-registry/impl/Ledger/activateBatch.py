# The guard verdict is applied once: a re-delivered message sees a batch that
# already left "pending" and answers the row unchanged, so the letter is not
# sent twice.
def activateBatch(input, io):
    batch_id = str(input.get("batchId") or "").strip()
    verdict = str(input.get("verdict") or "").strip()
    reason = str(input.get("reason") or "").strip()
    if not batch_id or verdict not in ("verified", "rejected"):
        raise ArcError("Invalid")
    row = io.fetch("Batch", batch_id)
    if row is None:
        raise ArcError("NotFound")
    if row["status"] != "pending":
        return row
    if verdict == "verified":
        return io.update("Batch", batch_id, {
            "status": "active",
            "verdict": verdict,
            "reason": "",
            "activatedAt": now(),
        })
    return io.update("Batch", batch_id, {
        "status": "rejected",
        "verdict": verdict,
        "reason": reason or "rejected by the serial guard",
    })

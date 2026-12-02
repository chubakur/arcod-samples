def setAttestation(input, io):
    batch_id = str(input.get("batchId") or "").strip()
    key = str(input.get("attestationKey") or "").strip()
    if not batch_id or not key:
        raise ArcError("Invalid")
    return io.update("Batch", batch_id, {"attestationKey": key})

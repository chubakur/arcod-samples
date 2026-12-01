def audit(input, io):
    return {
        "batches": int(io.get("audit:batches") or 0),
        "vatCents": int(io.get("audit:vatCents") or 0),
    }

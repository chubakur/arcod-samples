def audit(input, io):
    return {
        "runs": int(io.get("paid:runs") or 0),
        "netCents": int(io.get("paid:netCents") or 0),
    }

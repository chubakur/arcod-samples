def setCertificate(input, io):
    retirement_id = str(input.get("retirementId") or "").strip()
    key = str(input.get("certificateKey") or "").strip()
    if not retirement_id or not key:
        raise ArcError("Invalid")
    return io.update("Retirement", retirement_id, {"certificateKey": key})

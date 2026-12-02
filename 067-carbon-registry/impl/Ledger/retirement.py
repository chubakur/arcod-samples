def retirement(input, io):
    retirement_id = str(input.get("retirementId") or "").strip()
    row = io.fetch("Retirement", retirement_id)
    if row is None:
        raise ArcError("NotFound")
    return row

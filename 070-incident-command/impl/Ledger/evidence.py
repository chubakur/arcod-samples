def evidence(input, io):
    evidence_id = str(input.get("evidenceId") or "").strip()
    row = io.fetch("Evidence", evidence_id)
    if row is None:
        raise ArcError("NotFound")
    return row

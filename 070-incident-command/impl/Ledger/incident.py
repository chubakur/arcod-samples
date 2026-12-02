def incident(input, io):
    incident_id = str(input.get("incidentId") or "").strip()
    row = io.fetch("Incident", incident_id)
    if row is None:
        raise ArcError("NotFound")
    return row

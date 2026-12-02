# A repeat alert does not open a second incident: it increments the counter the
# statistics later divide by. One store step, so two consumers cannot lose a
# step (#10 honoured).
def attachAlert(input, io):
    incident_id = str(input.get("incidentId") or "").strip()
    current = io.fetch("Incident", incident_id)
    if current is None:
        raise ArcError("NotFound")
    io.updateWhere("Incident", {"id": incident_id}, {"alerts": {"inc": 1}})
    return io.fetch("Incident", incident_id)

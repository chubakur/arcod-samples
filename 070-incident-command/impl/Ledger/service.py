def service(input, io):
    service_id = str(input.get("serviceId") or "").strip()
    row = io.fetch("ServiceRec", service_id)
    if row is None:
        raise ArcError("NotFound")
    return row

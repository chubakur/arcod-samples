def project(input, io):
    project_id = str(input.get("projectId") or "").strip()
    row = io.fetch("Project", project_id)
    if row is None:
        raise ArcError("NotFound")
    return row

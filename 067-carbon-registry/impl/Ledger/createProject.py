# One project code is one registry entry: the unique claim answers Conflict.
def createProject(input, io):
    name = str(input.get("name") or "").strip()
    code = str(input.get("code") or "").strip().upper()
    country = str(input.get("country") or "").strip().upper()
    methodology = str(input.get("methodology") or "").strip()
    owner_id = str(input.get("ownerId") or "").strip()
    owner_email = str(input.get("ownerEmail") or "").strip()
    if not name or not code or not country or not owner_id or not owner_email:
        raise ArcError("Invalid")
    return io.insert("Project", {
        "id": io.new(),
        "ownerId": owner_id,
        "ownerEmail": owner_email,
        "name": name,
        "code": code,
        "country": country,
        "methodology": methodology or "VCS-001",
        "createdAt": now(),
    })

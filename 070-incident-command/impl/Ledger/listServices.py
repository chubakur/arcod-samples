def listServices(input, io):
    found = io.find("ServiceRec", {"order": "createdAt asc", "limit": 200})
    return [
        {
            "id": row["id"],
            "name": row["name"],
            "slug": row["slug"],
            "tier": row["tier"],
            "team": row["team"],
            "oncallEmail": row["oncallEmail"],
            "createdAt": row["createdAt"],
        }
        for row in found["items"]
    ]

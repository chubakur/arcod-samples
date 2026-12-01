# One action, one counter. The tenant id is part of the key, so an admin total
# is a handful of reads and no tenant can see another tenant's numbers.
def audit(input, io):
    tenant_id = str(input.get("tenantId") or "").strip()
    action = str(input.get("action") or "").strip()
    if not tenant_id or not action:
        return {"skipped": True}
    key = "audit:" + tenant_id + ":" + action
    io.set(key, int(io.get(key) or 0) + 1)
    return {"ok": True}

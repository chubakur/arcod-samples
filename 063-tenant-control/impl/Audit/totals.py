def totals(input, io):
    tenant_id = str(input.get("tenantId") or "").strip()
    return {
        "tenantId": tenant_id,
        "invites": int(io.get("audit:" + tenant_id + ":member.invited") or 0),
        "accepted": int(io.get("audit:" + tenant_id + ":member.accepted") or 0),
        "usageEvents": int(io.get("audit:" + tenant_id + ":usage.recorded") or 0),
    }

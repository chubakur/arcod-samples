# The chain is written here, not at row creation: a row is created before the
# sealer runs, so only the sealer knows which seal precedes this one.
def setSeal(input, io):
    evidence_id = str(input.get("evidenceId") or "").strip()
    prev = str(input.get("prev") or "").strip()
    sha = str(input.get("sha256") or "").strip()
    chain = str(input.get("chain") or "").strip()
    current = io.fetch("Evidence", evidence_id)
    if current is None:
        raise ArcError("NotFound")
    io.updateWhere("Evidence", {"id": evidence_id}, {
        "prev": prev,
        "sha256": sha,
        "chain": chain,
        "sealedAt": now(),
    })
    return io.fetch("Evidence", evidence_id)

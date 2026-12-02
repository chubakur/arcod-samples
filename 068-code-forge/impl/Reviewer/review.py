# The review policy: numbers in, verdict out. The service owns no table, so the
# schema keeps one writer; its two counters are raw keys in the shared store
# (io.counter writes INCRBY, the same namespace the Go kit numbers).
NL = chr(10)


def review(input, io):
    pr_id = str(input.get("prId") or "")
    title = str(input.get("title") or "")
    author = str(input.get("author") or "")
    patch_key = str(input.get("patchKey") or "")
    findings_text = str(input.get("findings") or "")
    try:
        additions = int(input.get("additions") or 0)
        deletions = int(input.get("deletions") or 0)
        files_changed = int(input.get("filesChanged") or 0)
    except (TypeError, ValueError):
        additions, deletions, files_changed = 0, 0, 0

    findings = [item.strip() for item in findings_text.split(NL) if item.strip()]
    kinds = set()
    for item in findings:
        kinds.add(item.split("|")[0])

    # A leaked key is never a warning: it blocks the pull regardless of size.
    blocking = bool(kinds & {"aws-key", "private-key", "password"})
    score = additions + deletions + files_changed * 5 + len(findings) * 15
    if score > 100:
        score = 100
    if blocking:
        score = max(score, 80)
        verdict = "blocked"
    elif score >= 35:
        verdict = "warn"
    else:
        verdict = "pass"

    notes = "policy: " + ("secret" if blocking else "hygiene")
    notes += "; files: " + str(files_changed) + "; findings: " + str(len(findings))
    if findings:
        notes += "; " + "; ".join(findings[:5])

    io.counter("forge:reviews", 1)
    if blocking:
        io.counter("forge:blocked", 1)

    io.publish("pr_reviewed", {
        "prId": pr_id,
        "verdict": verdict,
        "score": score,
        "notes": notes,
        "additions": additions,
        "deletions": deletions,
        "filesChanged": files_changed,
        "patchKey": patch_key,
    })
    return {"ok": True, "prId": pr_id, "title": title, "author": author, "verdict": verdict, "score": score}

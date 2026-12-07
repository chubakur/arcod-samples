# The quality engineer reads the samples Node wrote to S3, computes the
# capability indices and writes the report back. No SQL: one SQL writer in the
# system keeps the shared migration log simple (#110), and S3 is the hand-off.
import json
import math


def score(input, io):
    inspection_id = str(input.get("inspectionId") or "").strip()
    run_id = str(input.get("runId") or "").strip()
    source_key = str(input.get("sourceKey") or "").strip()
    at = str(input.get("at") or "")
    if not inspection_id or not source_key:
        return {"skipped": True}

    raw = io.blobGet(source_key)
    if not raw:
        return {"skipped": True, "reason": "sample object missing"}
    data = json.loads(raw)
    values = [float(value) for value in (data.get("measurements") or [])]
    if len(values) < 2:
        return {"skipped": True, "reason": "not enough samples"}

    usl = float(data.get("usl"))
    lsl = float(data.get("lsl"))
    count = len(values)
    mean = sum(values) / count
    variance = sum((value - mean) ** 2 for value in values) / (count - 1)
    sigma = math.sqrt(variance)

    if sigma > 0:
        cp = (usl - lsl) / (6.0 * sigma)
        cpu = (usl - mean) / (3.0 * sigma)
        cpl = (mean - lsl) / (3.0 * sigma)
        cpk = min(cpu, cpl)
    else:
        cp = 0.0
        cpk = 0.0

    if cpk >= 1.33:
        verdict = "capable"
    elif cpk >= 1.0:
        verdict = "marginal"
    else:
        verdict = "incapable"

    report_key = "quality/" + inspection_id + ".json"
    report = {
        "inspectionId": inspection_id,
        "runId": run_id,
        "sampleSize": count,
        "mean": round(mean, 6),
        "stdev": round(sigma, 6),
        "cp": round(cp, 6),
        "cpk": round(cpk, 6),
        "usl": usl,
        "lsl": lsl,
        "verdict": verdict,
    }
    io.blobPut(report_key, json.dumps(report), "application/json")
    scored = int(io.counter("inspections:scored", 1) or 0)
    io.publish("inspection_scored", {
        "inspectionId": inspection_id,
        "runId": run_id,
        "mean": mean,
        "stdev": sigma,
        "cp": cp,
        "cpk": cpk,
        "verdict": verdict,
        "reportKey": report_key,
        "at": at,
    })
    return {"ok": True, "cpk": cpk, "verdict": verdict, "scored": scored}

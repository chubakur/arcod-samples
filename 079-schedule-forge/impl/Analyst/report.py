# The analyst turns the durable summary into a delivery report. It reads one
# S3 object written by Node, so a lost queue message cannot invent a run.
import json


def _int(value, default=0):
    try:
        return int(value)
    except (TypeError, ValueError):
        return default


def report(input, io):
    run_id = str(input.get("runId") or "")
    summary_key = str(input.get("summaryKey") or "")
    if not run_id or not summary_key:
        return {"ok": False, "skipped": True}

    raw = io.blobGet(summary_key)
    if raw is None:
        return {"ok": False, "reason": "summary_missing"}
    try:
        summary = json.loads(raw)
    except ValueError:
        return {"ok": False, "reason": "summary_invalid"}

    batches = summary.get("batches") or []
    sizes = sorted(_int(batch.get("bytes")) for batch in batches)
    total = len(batches)
    ok = _int(summary.get("okBatches"))
    failed = _int(summary.get("failedBatches"))
    attempts = _int(summary.get("attempts"))
    retry_overhead = max(0, attempts - total)
    quality = int(round((ok * 100.0) / total)) if total else 0
    p95 = sizes[min(len(sizes) - 1, int(len(sizes) * 0.95))] if sizes else 0

    report = {
        "runId": run_id,
        "scheduleId": str(summary.get("scheduleId") or ""),
        "phase": str(summary.get("phase") or ""),
        "batches": total,
        "okBatches": ok,
        "failedBatches": failed,
        "attempts": attempts,
        "retryOverhead": retry_overhead,
        "qualityPct": quality,
        "payloadBytes": _int(summary.get("payloadBytes")),
        "batchBytesP95": p95,
        "gatewayStatuses": sorted({_int(batch.get("httpStatus")) for batch in batches}),
    }
    report_key = "reports/" + run_id + ".json"
    io.blobPut(report_key, json.dumps(report, separators=(",", ":"), sort_keys=True), "application/json")
    io.publish("report_ready", {
        "runId": run_id,
        "reportKey": report_key,
        "qualityPct": quality,
        "retryOverhead": retry_overhead,
        "at": str(summary.get("at") or ""),
    })
    return report

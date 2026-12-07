# Read every chunk back from S3 and recompute its digest. The manifest is the
# contract between the Go writer and this verifier; a missing object or a
# changed byte fails the snapshot instead of blessing it.
import hashlib
import json


def _text(input, name):
    value = input.get(name)
    return value if isinstance(value, str) else ""


def verify(input, io):
    snapshot_id = _text(input, "snapshotId")
    manifest_key = _text(input, "manifestKey")
    whole_digest = _text(input, "wholeDigest")
    if not snapshot_id or not manifest_key:
        return {"ok": False, "skipped": True}

    raw = io.blobGet(manifest_key)
    if raw is None:
        return {"ok": False, "reason": "manifest_missing"}

    try:
        manifest = json.loads(raw)
    except ValueError:
        return {"ok": False, "reason": "manifest_invalid"}

    ok = True
    checked = 0
    total_bytes = 0
    bad = ""
    for chunk in manifest.get("chunks", []):
        key = chunk.get("key", "")
        expected = chunk.get("digest", "")
        data = io.blobGetBytes(key)
        if data is None:
            ok = False
            bad = bad or key
            continue
        actual = hashlib.sha256(data).hexdigest()
        if actual != expected:
            ok = False
            bad = bad or key
            continue
        checked += 1
        total_bytes += len(data)

    report = {
        "snapshotId": snapshot_id,
        "ok": ok,
        "chunks": checked,
        "bytes": total_bytes,
        "badDigest": bad,
        "wholeDigest": whole_digest,
    }
    report_key = "reports/" + snapshot_id + ".json"
    io.blobPut(report_key, json.dumps(report, separators=(",", ":")), "application/json")
    io.publish("snapshot_verified", {
        "snapshotId": snapshot_id,
        "ok": ok,
        "chunks": checked,
        "storedBytes": int(input.get("storedBytes") or 0),
        "savedBytes": int(input.get("savedBytes") or 0),
        "manifestKey": manifest_key,
        "reportKey": report_key,
        "at": _text(input, "at"),
    })
    return report

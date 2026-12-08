# A CSV manifest from the room snapshot. csv owns the quoting, so a title with
# a comma or a quote survives; the totals travel back on the queue.
import csv
import json


class _Sink:
    def __init__(self):
        self.parts = []

    def write(self, chunk):
        self.parts.append(chunk)
        return len(chunk)


def manifest(input, io):
    room_id = input.get("roomId") if isinstance(input.get("roomId"), str) else ""
    export_key = input.get("exportKey") if isinstance(input.get("exportKey"), str) else ""
    if not room_id or not export_key:
        return {"ok": False, "skipped": True}

    raw = io.blobGet(export_key)
    if raw is None:
        return {"ok": False, "reason": "export_missing"}
    try:
        snapshot = json.loads(raw)
    except ValueError:
        return {"ok": False, "reason": "export_invalid"}

    docs = snapshot.get("docs") or []
    sink = _Sink()
    writer = csv.writer(sink, lineterminator="\n")
    writer.writerow(["id", "title", "filename", "phase", "sizeBytes", "sha256"])
    clean = 0
    flagged = 0
    total_bytes = 0
    for doc in docs:
        phase = str(doc.get("phase") or "")
        size = int(doc.get("sizeBytes") or 0)
        total_bytes += size
        if phase in ("clean", "certified", "published"):
            clean += 1
        elif phase == "flagged":
            flagged += 1
        writer.writerow([
            str(doc.get("id") or ""),
            str(doc.get("title") or ""),
            str(doc.get("filename") or ""),
            phase,
            size,
            str(doc.get("sha256") or ""),
        ])

    text = "".join(sink.parts)
    report_key = "rooms/" + room_id + "/manifest.csv"
    io.blobPut(report_key, text, "text/csv; charset=utf-8")
    io.publish("manifest_ready", {
        "roomId": room_id,
        "reportKey": report_key,
        "rows": len(docs),
        "clean": clean,
        "flagged": flagged,
        "totalBytes": total_bytes,
    })
    return {"ok": True, "rows": len(docs), "reportKey": report_key}

# The DSMB pack is a CSV built from the unblinded snapshot Node froze. The
# counters travel back on the queue; the rows keep the arm, the site and the kit.
import csv
import json
from io import StringIO


def buildDsmb(input, io):
    report_id = str(input.get("reportId") or "")
    snapshot_key = str(input.get("snapshotKey") or "")
    if not report_id or not snapshot_key:
        return {"ok": False, "skipped": True}
    raw = io.blobGet(snapshot_key)
    if raw is None:
        return {"ok": False, "reason": "snapshot_missing"}
    try:
        snapshot = json.loads(raw)
    except ValueError:
        return {"ok": False, "reason": "snapshot_invalid"}

    subjects = snapshot.get("subjects") or []
    diaries = snapshot.get("diaries") or []
    aes = snapshot.get("aes") or []
    arms = (snapshot.get("trial") or {}).get("arms") or []
    arm_a_name = str(arms[0]) if len(arms) > 0 else "A"
    arm_b_name = str(arms[1]) if len(arms) > 1 else "B"

    enrolled = [row for row in subjects if str(row.get("status") or "") == "enrolled"]
    arm_a = len([row for row in enrolled if str(row.get("arm") or "") == arm_a_name])
    arm_b = len([row for row in enrolled if str(row.get("arm") or "") == arm_b_name])
    serious = len([row for row in aes if bool(row.get("serious"))])

    diary_by_subject = {}
    for row in diaries:
        key = str(row.get("subjectId") or "")
        diary_by_subject[key] = diary_by_subject.get(key, 0) + 1
    ae_by_subject = {}
    for row in aes:
        key = str(row.get("subjectId") or "")
        ae_by_subject[key] = max(ae_by_subject.get(key, 0), int(row.get("grade") or 0))

    sink = StringIO()
    writer = csv.writer(sink, lineterminator="\n")
    writer.writerow(["subjectId", "site", "code", "arm", "kit", "status", "diaries", "maxAeGrade"])
    for row in subjects:
        sid = str(row.get("id") or "")
        writer.writerow([
            sid,
            str(row.get("site") or ""),
            str(row.get("code") or ""),
            str(row.get("arm") or ""),
            str(row.get("kit") or ""),
            str(row.get("status") or ""),
            diary_by_subject.get(sid, 0),
            ae_by_subject.get(sid, 0),
        ])
    text = sink.getvalue()

    io.queuePublish("dsmb_ready", {
        "reportId": report_id,
        "csv": text,
        "enrolled": len(enrolled),
        "armA": arm_a,
        "armB": arm_b,
        "seriousAes": serious,
        "diaryEntries": len(diaries),
    })
    return {"ok": True, "enrolled": len(enrolled), "armA": arm_a, "armB": arm_b}

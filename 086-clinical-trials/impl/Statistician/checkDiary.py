# The protocol window is days 1..14 after enrollment. A diary outside it is
# flagged for the site, never silently accepted and never dropped.
def checkDiary(input, io):
    diary_id = str(input.get("diaryId") or "")
    day = int(input.get("day") or 0)
    score = int(input.get("score") or 0)
    if not diary_id:
        return {"ok": False, "skipped": True}
    if day < 1 or day > 14:
        outcome = "out_of_window"
        note = "day " + str(day) + " is outside the day 1..14 window"
    elif score < 0 or score > 100:
        outcome = "invalid_score"
        note = "score " + str(score) + " is outside 0..100"
    else:
        outcome = "accepted"
        note = "day " + str(day) + ", score " + str(score)
    io.queuePublish("diary_checked", {"diaryId": diary_id, "outcome": outcome, "note": note})
    return {"ok": True, "outcome": outcome}

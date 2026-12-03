# Activity counters for one room. Comments carry their mention count, so one
# message moves both counters; attachments move their own.
def tally(input, io):
    room_id = str(input.get("roomId") or "")
    kind = str(input.get("kind") or "")
    try:
        mentions = int(input.get("mentions") or 0)
    except (TypeError, ValueError):
        mentions = 0
    if not room_id:
        return {"ok": False, "skipped": True}
    if kind == "comment":
        io.counter("tally:" + room_id + ":comments", 1)
        if mentions > 0:
            io.counter("tally:" + room_id + ":mentions", mentions)
    elif kind == "attachment":
        io.counter("tally:" + room_id + ":attachments", 1)
    else:
        return {"ok": False, "kind": kind}
    return {"ok": True, "roomId": room_id, "kind": kind}

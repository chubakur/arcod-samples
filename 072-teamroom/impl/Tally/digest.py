# The digest reads the raw counters the tally job moves. A counter read is the
# same INCRBY with zero, because io.counter is the raw-key method of the kit.
NL = chr(10)


def digest(input, io):
    room_id = str(input.get("roomId") or "")
    owner = str(input.get("ownerEmail") or "")
    if not room_id:
        return {"ok": False, "skipped": True}

    comments = int(io.counter("tally:" + room_id + ":comments", 0))
    mentions = int(io.counter("tally:" + room_id + ":mentions", 0))
    attachments = int(io.counter("tally:" + room_id + ":attachments", 0))

    text = "Room " + room_id + " digest" + NL
    text += "comments=" + str(comments) + NL
    text += "mentions=" + str(mentions) + NL
    text += "attachments=" + str(attachments)
    io.set("digest:" + room_id, text)
    io.queuePublish("digest_ready", {
        "roomId": room_id,
        "text": text,
        "ownerEmail": owner,
        "comments": comments,
        "attachments": attachments,
    })
    return {"ok": True, "comments": comments, "attachments": attachments}

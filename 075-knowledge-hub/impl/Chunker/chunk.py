# A window, not a paragraph splitter: fixed word counts with an overlap keep a
# sentence that crosses a boundary retrievable from both sides. The chunk file
# is the hand-off; Node and Go each get a pointer and never read the original.
import json

CHUNK_WORDS = 40
OVERLAP_WORDS = 10
MAX_CHUNKS = 60


def chunk(input, io):
    document_id = str(input.get("documentId") or "").strip()
    space_id = str(input.get("spaceId") or "").strip()
    blob_key = str(input.get("blobKey") or "").strip()
    title = str(input.get("title") or "").strip()
    at = str(input.get("at") or "").strip()
    if not document_id or not space_id or not blob_key:
        return {"skipped": True}

    text = io.blobGet(blob_key)
    if not text:
        return {"skipped": True, "reason": "document object missing"}

    words = str(text).split()
    if not words:
        return {"skipped": True, "reason": "document is empty"}

    stride = CHUNK_WORDS - OVERLAP_WORDS
    chunks = []
    start = 0
    while start < len(words) and len(chunks) < MAX_CHUNKS:
        window = words[start:start + CHUNK_WORDS]
        if len(window) < 3:
            break
        chunks.append({
            "ordinal": len(chunks),
            "text": " ".join(window),
            "words": len(window),
        })
        if start + CHUNK_WORDS >= len(words):
            break
        start += stride

    if not chunks:
        return {"skipped": True, "reason": "no window produced"}

    body = {
        "documentId": document_id,
        "spaceId": space_id,
        "title": title,
        "count": len(chunks),
        "chunks": chunks,
        "at": at,
    }
    chunk_key = "chunks/" + document_id + ".json"
    io.blobPut(chunk_key, json.dumps(body, separators=(",", ":")), "application/json")
    digest = io.digest("sha256", str(text))

    pointer = {
        "documentId": document_id,
        "spaceId": space_id,
        "chunkKey": chunk_key,
        "count": len(chunks),
        "sha256": digest,
        "at": at,
    }
    io.publish("doc_chunked", pointer)
    io.publish("doc_scan", {
        "documentId": document_id,
        "spaceId": space_id,
        "chunkKey": chunk_key,
        "count": len(chunks),
        "at": at,
    })
    return {"ok": True, "chunks": len(chunks), "key": chunk_key, "sha256": digest}

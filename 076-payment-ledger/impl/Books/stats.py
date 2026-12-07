def stats(input, io):
    built = 0
    try:
        built = int(io.counter("statements:built", 0) or 0)
    except Exception:
        built = 0
    return {"built": built, "ok": True}

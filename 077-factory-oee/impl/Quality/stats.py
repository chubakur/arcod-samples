def stats(input, io):
    scored = int(io.counter("inspections:scored", 0) or 0)
    return {"scored": scored}

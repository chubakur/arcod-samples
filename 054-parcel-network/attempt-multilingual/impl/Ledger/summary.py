def summary(input, io):
    return {"total": io.count("Parcel", {}), "codCents": int(io.aggregate("Parcel", {"field": "codCents", "op": "sum"}) or 0)}

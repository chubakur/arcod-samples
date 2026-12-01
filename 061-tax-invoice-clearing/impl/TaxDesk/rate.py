# Country VAT rates in basis points. An unknown country is a 400 before a
# company row exists; the edge never carries a second copy of this table.
RATES = {
    "DE": 1900,
    "FR": 2000,
    "IT": 2200,
    "ES": 2100,
    "NL": 2100,
    "GB": 2000,
    "PL": 2300,
}


def rate(input, io):
    country = str(input.get("country") or "").strip().upper()
    if country not in RATES:
        raise ArcError("Invalid")
    return {"country": country, "rateBps": RATES[country]}

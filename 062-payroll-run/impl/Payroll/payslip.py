# Country payroll rules in basis points. The edge never carries a second copy:
# a new country is one table row here. An unknown country is a 400.
RULES = {
    "DE": (2000, 2000),
    "FR": (2200, 2100),
    "GB": (2000, 1200),
    "PL": (1200, 1800),
    "NL": (2100, 1900),
}


def payslip(input, io):
    gross = int(input.get("grossCents") or 0)
    country = str(input.get("country") or "").strip().upper()
    if country not in RULES or gross < 0:
        raise ArcError("Invalid")
    tax_bps, social_bps = RULES[country]
    tax = (gross * tax_bps + 5000) // 10000
    social = (gross * social_bps + 5000) // 10000
    net = gross - tax - social
    return {
        "taxCents": tax,
        "socialCents": social,
        "netCents": net,
        "taxBps": tax_bps,
        "socialBps": social_bps,
    }

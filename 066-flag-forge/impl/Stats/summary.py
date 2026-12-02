# The summary is computed from the live aggregate keys, not from ClickHouse:
# a conclusion must see the same numbers the consumer just wrote, even while
# the archive job is still filling the lake. The z-test is two-proportion
# against the control row, written without importing math (** 0.5 is sqrt).
def _rate(conversions, exposures):
    if exposures <= 0:
        return 0.0
    return float(conversions) / float(exposures)


def summary(input, io):
    experiment_id = str(input.get("experimentId") or "")
    raw_names = io.get("exp:" + experiment_id + ":variants")
    names = []
    if isinstance(raw_names, str) and raw_names:
        names = [name for name in raw_names.split("|") if name]

    rows = []
    total_exposures = 0
    total_conversions = 0
    for index, name in enumerate(names):
        current = io.get("agg:" + experiment_id + ":" + name)
        exposures, conversions = 0, 0
        if isinstance(current, str) and "|" in current:
            left, right = current.split("|", 1)
            exposures = int(left or 0)
            conversions = int(right or 0)
        total_exposures += exposures
        total_conversions += conversions
        rows.append({
            "variant": name,
            "exposures": exposures,
            "conversions": conversions,
            "rate": _rate(conversions, exposures),
            "zscore": 0.0,
            "control": index == 0,
        })

    if len(rows) >= 2:
        control = rows[0]
        base = control["rate"]
        n0 = control["exposures"]
        for row in rows[1:]:
            n1 = row["exposures"]
            if n0 <= 0 or n1 <= 0:
                continue
            pooled = float(control["conversions"] + row["conversions"]) / float(n0 + n1)
            variance = pooled * (1.0 - pooled) * ((1.0 / n0) + (1.0 / n1))
            if variance > 0:
                row["zscore"] = (row["rate"] - base) / (variance ** 0.5)

    leader = ""
    significant = False
    best = 0.0
    for row in rows[1:]:
        if row["zscore"] >= 1.96 and row["zscore"] > best:
            best = row["zscore"]
            leader = row["variant"]
    significant = leader != ""

    return {
        "experimentId": experiment_id,
        "variants": rows,
        "totalExposures": total_exposures,
        "totalConversions": total_conversions,
        "leader": leader,
        "significant": significant,
    }

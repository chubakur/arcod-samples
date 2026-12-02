# One consumer, one read-modify-write per event. The marker key makes a
# re-delivered message idempotent; the aggregate is a plain "n|c" string
# because a Python body cannot import json and the other runtimes can split it.
def _bump(io, experiment_id, variant, is_exposure):
    key = "agg:" + experiment_id + ":" + variant
    current = io.get(key)
    if not isinstance(current, str) or "|" not in current:
        exposures, conversions = 0, 0
    else:
        left, right = current.split("|", 1)
        exposures = int(left or 0)
        conversions = int(right or 0)
    if is_exposure:
        exposures += 1
    else:
        conversions += 1
    io.set(key, str(exposures) + "|" + str(conversions))


def tally(input, io):
    kind = str(input.get("kind") or "")
    experiment_id = str(input.get("experimentId") or "")
    flag_key = str(input.get("flagKey") or "")
    variant = str(input.get("variant") or "")
    subject_id = str(input.get("subjectId") or "")
    at = str(input.get("at") or "")
    if not experiment_id or not variant or not subject_id:
        return {"skipped": True}

    if kind == "exposure":
        marker = "seen:exp:" + experiment_id + ":" + subject_id
        if not io.has(marker):
            io.set(marker, "1")
            _bump(io, experiment_id, variant, True)
    elif kind == "conversion":
        marker = "seen:conv:" + experiment_id + ":" + subject_id
        if not io.has(marker):
            io.set(marker, "1")
            _bump(io, experiment_id, variant, False)
    else:
        return {"skipped": True}

    io.publish("telemetry", {
        "kind": kind,
        "experimentId": experiment_id,
        "flagKey": flag_key,
        "variant": variant,
        "subjectId": subject_id,
        "at": at,
    })
    return {"counted": True}

# Stdlib-only body: price the test, apply the plan's share, keep the invoice
# in redis under the sample id and publish the totals for the Node consumer.
# A retried call returns the stored invoice instead of billing twice.
PRICES = {"GLU": 1200, "HGB": 900, "TSH": 2100}
COVERAGE = {"basic": 60, "plus": 80}


def quote(input, io):
    sample_id = str(input.get("sampleId") or "").strip()
    test_code = str(input.get("testCode") or "").strip().upper()
    plan = str(input.get("plan") or "basic").strip()
    if not sample_id or test_code not in PRICES:
        raise ArcError("Invalid")

    existing = io.get("invoice:" + sample_id)
    if isinstance(existing, dict):
        return existing

    amount = PRICES[test_code]
    share = COVERAGE.get(plan, 60)
    covered = amount * share // 100
    invoice = {
        "id": io.new(),
        "sampleId": sample_id,
        "testCode": test_code,
        "amountCents": amount,
        "coverageCents": covered,
        "patientCents": amount - covered,
        "plan": plan,
        "status": "issued",
        "createdAt": now(),
    }
    io.set("invoice:" + sample_id, invoice)
    io.publish("invoice", {
        "sampleId": sample_id,
        "amountCents": amount,
        "coverageCents": covered,
        "patientCents": amount - covered,
    })
    return invoice

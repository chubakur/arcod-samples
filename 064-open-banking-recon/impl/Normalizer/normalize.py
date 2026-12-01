# Bank references arrive decorated: " inv/1001 ", "INV-1001", "inv 1001".
# The canonical form is digits and letters only, with the INV prefix dropped.
# The fee is 0.5% with a 50-cent floor, and a currency the account does not use
# is a flag for the matcher, not a reason to drop the transaction.
def normalize(input, io):
    tx_id = str(input.get("txId") or "").strip()
    account_id = str(input.get("accountId") or "").strip()
    external_id = str(input.get("externalId") or "").strip()
    bank_ref = str(input.get("bankRef") or "").strip().upper()
    currency = str(input.get("currency") or "").strip().upper()
    expected = str(input.get("expectedCurrency") or "").strip().upper()
    flags = str(input.get("flags") or "").strip()
    risk = int(input.get("riskScore") or 0)

    if not tx_id or not account_id or not external_id or not bank_ref:
        return {"skipped": True}

    ref = bank_ref.replace(" ", "")
    if ref.startswith("INV/") or ref.startswith("INV-"):
        ref = ref[4:]
    canonical = ""
    for ch in ref:
        if ch.isalnum():
            canonical = canonical + ch
    if not canonical:
        canonical = ref

    parts = [part for part in flags.split(",") if part]
    if expected and currency and currency != expected and "currency_mismatch" not in parts:
        parts.append("currency_mismatch")
    joined = ",".join(parts)

    amount = int(input.get("amountCents") or 0)
    fee = int(amount * 5 / 1000)
    if fee < 50:
        fee = 50

    io.publish("normalized", {
        "txId": tx_id,
        "accountId": account_id,
        "normalizedRef": canonical,
        "feeCents": fee,
        "riskScore": risk,
        "flags": joined,
    })
    return {"ok": True, "normalizedRef": canonical, "feeCents": fee}

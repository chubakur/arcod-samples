# Stdlib-only body. Tax is 20% rounded to the nearest cent; the invoice layout
# lives here so the Node consumer stores the bytes without re-implementing it.
def render(input, io):
    invoice_id = str(input.get("invoiceId") or "")
    account_name = str(input.get("accountName") or "")
    period = str(input.get("period") or "")
    api_calls = int(input.get("apiCalls") or 0)
    storage_gb = int(input.get("storageGb") or 0)
    egress_gb = int(input.get("egressGb") or 0)
    api_cents = int(input.get("apiCents") or 0)
    storage_cents = int(input.get("storageCents") or 0)
    egress_cents = int(input.get("egressCents") or 0)
    subtotal = int(input.get("subtotalCents") or 0)
    if not invoice_id or not period:
        raise ArcError("Invalid")

    tax = (subtotal * 20 + 50) // 100
    total = subtotal + tax
    lines = [
        "INVOICE " + period,
        "invoice id: " + invoice_id,
        "customer: " + account_name,
        "",
        "api calls:  %d  %d cents" % (api_calls, api_cents),
        "storage:    %d GB  %d cents" % (storage_gb, storage_cents),
        "egress:     %d GB  %d cents" % (egress_gb, egress_cents),
        "",
        "subtotal:   %d cents" % subtotal,
        "tax 20%%:    %d cents" % tax,
        "total:      %d cents" % total,
        "",
    ]
    return {"body": "\n".join(lines), "taxCents": tax, "totalCents": total}

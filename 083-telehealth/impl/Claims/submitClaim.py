# Claims is Python's part of the chain. It reads the visit notes Node wrote,
# builds a CSV claim with the stdlib csv module (#113), submits it to the
# insurer and publishes the adjudication. It owns no SQL: the row is Node's.
import csv
import json


class _Sink:
    def __init__(self):
        self.parts = []

    def write(self, chunk):
        self.parts.append(chunk)
        return len(chunk)


def submitClaim(input, io):
    claim_id = str(input.get("claimId") or "")
    appointment_id = str(input.get("appointmentId") or "")
    patient_id = str(input.get("patientId") or "")
    member_id = str(input.get("memberId") or "")
    diagnosis = str(input.get("diagnosis") or "")
    notes_key = str(input.get("notesKey") or "")
    amount = int(input.get("amountCents") or 0)
    if not claim_id or not appointment_id or amount <= 0:
        return {"ok": False, "skipped": True}

    notes = io.blobGet(notes_key) if notes_key else None
    if notes is None:
        return {"ok": False, "reason": "notes_missing"}

    sink = _Sink()
    writer = csv.writer(sink, lineterminator="\n")
    writer.writerow(["claimId", "appointmentId", "memberId", "diagnosis", "amountCents"])
    writer.writerow([claim_id, appointment_id, member_id, diagnosis, amount])
    writer.writerow(["notes", str(notes).replace("\n", " ")[:200], "", "", ""])
    receipt_key = "claims/" + claim_id + ".csv"
    io.blobPut(receipt_key, "".join(sink.parts), "text/csv; charset=utf-8")

    reply = io.remote("Insurer", "claims", {
        "claimId": claim_id,
        "memberId": member_id,
        "diagnosis": diagnosis,
        "amountCents": amount,
    })
    if not reply or not (200 <= int(reply.get("status") or 0) < 300):
        raise RuntimeError("insurer did not adjudicate claim " + claim_id)
    body = reply.get("body") or {}
    approved = int(body.get("approvedCents") or 0)
    patient_cents = int(body.get("patientCents") or 0)
    claim_ref = str(body.get("claimRef") or "")

    io.publish("claim_prepared", {
        "claimId": claim_id,
        "appointmentId": appointment_id,
        "patientId": patient_id,
        "amountCents": amount,
        "receiptKey": receipt_key,
        "approvedCents": approved,
        "patientCents": patient_cents,
        "claimRef": claim_ref,
    })
    return {"ok": True, "amountCents": amount, "receiptKey": receipt_key,
            "approvedCents": approved, "patientCents": patient_cents,
            "claimRef": claim_ref}

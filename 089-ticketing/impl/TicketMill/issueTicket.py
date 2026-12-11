# The ticket mill is Python: it renders the ticket text from the message,
# writes it to S3 under the key Node reserved and answers on the queue. It owns
# no table, so a retry rewrites the same object and publishes the same ready
# message; the Node consumer is the one that guards the row.
def issueTicket(input, io):
    ticket_id = str(input.get("ticketId") or "")
    order_id = str(input.get("orderId") or "")
    ticket_key = str(input.get("ticketKey") or "")
    event_id = str(input.get("eventId") or "")
    event_name = str(input.get("eventName") or "")
    seat_label = str(input.get("seatLabel") or "")
    buyer_email = str(input.get("buyerEmail") or "")
    amount_cents = int(input.get("amountCents") or 0)
    if not ticket_id or not ticket_key or not order_id:
        return {"ok": False, "skipped": True}

    lines = [
        "TICKET " + ticket_id,
        "ORDER " + order_id,
        "EVENT " + event_id,
        "EVENTNAME " + event_name,
        "SEAT " + seat_label,
        "BUYER " + buyer_email,
        "AMOUNT " + str(amount_cents),
        "",
        "Admit one. The gate claims this ticket id once.",
    ]
    io.blobPut(ticket_key, "\n".join(lines) + "\n", "text/plain; charset=utf-8")
    io.queuePublish("ticket_ready", {
        "ticketId": ticket_id,
        "orderId": order_id,
        "ticketKey": ticket_key,
        "seatLabel": seat_label,
        "buyerEmail": buyer_email,
    })
    return {"ok": True, "ticketId": ticket_id, "ticketKey": ticket_key}

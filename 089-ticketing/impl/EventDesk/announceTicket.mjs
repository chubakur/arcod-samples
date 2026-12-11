// Python put the ticket into S3. The desk records the row once and mails the
// buyer; a redelivery finds the order already ticketed and skips.
export async function announceTicket(input, io) {
  const orderId = String(input.orderId || '');
  const ticketId = String(input.ticketId || '');
  const ticketKey = String(input.ticketKey || '');
  const row = await io.fetch('Order', orderId);
  if (!row) return { ok: false, reason: 'order_missing' };
  if (String(row.ticketKey || '')) return { ok: false, skipped: true };
  if (!ticketId || !ticketKey) return { ok: false, reason: 'ticket_missing' };

  const now = new Date().toISOString();
  await io.insert('Ticket', {
    id: ticketId,
    orderId,
    eventId: String(row.eventId),
    seatLabel: String(row.seatLabel),
    buyerEmail: String(row.buyerEmail),
    ticketKey,
    state: 'issued',
    createdAt: now,
  });
  await io.update('Order', orderId, { ticketKey });
  const buyer = String(input.buyerEmail || row.buyerEmail || '');
  if (buyer) {
    await io.mailSend({
      from: 'boxoffice@ticketing.test',
      to: buyer,
      subject: 'Your ticket ' + String(row.seatLabel) + ' — ' + String(input.ticketId),
      text: 'Your seat ' + String(row.seatLabel) + ' is confirmed.' + String.fromCharCode(10)
        + 'Order: ' + orderId + String.fromCharCode(10)
        + 'Ticket: ' + ticketId + String.fromCharCode(10)
        + 'Object: ' + ticketKey + String.fromCharCode(10),
    });
  }
  return { ok: true, ticketId, ticketKey };
}

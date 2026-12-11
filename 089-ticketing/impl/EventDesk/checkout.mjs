// The cash desk charges the acquirer before it writes anything. An approved
// charge books the order, marks the seat sold and publishes the ticket job; a
// declined card is a declared 402 and keeps the hold alive for a retry.
export async function checkout(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const roles = Array.isArray(actor.roles) ? actor.roles : [];
  if (!roles.includes('buyer')) return { error: 'Forbidden' };

  const eventId = String(input.eventId || '');
  const seatId = String(input.seatId || '');
  const holdId = String(input.holdId || '');
  const methodToken = String(input.methodToken || '').trim();
  if (!holdId || !methodToken) return { error: 'Invalid' };

  const show = await io.fetch('Event', eventId);
  if (!show) return { error: 'NotFound' };
  const seat = await io.fetch('Seat', seatId);
  if (!seat || String(seat.eventId) !== eventId) return { error: 'NotFound' };
  if (String(seat.state) !== 'free') return { error: 'Conflict' };

  const rec = await io.get('holdrec:' + eventId + ':' + seatId);
  if (!rec || String(rec.holdId) !== holdId) return { error: 'Conflict' };
  if (String(rec.buyerEmail) !== String(actor.email || '')) return { error: 'Conflict' };

  const orderId = await io.new();
  const ticketId = await io.new();
  const amountCents = Number(seat.priceCents);
  const reply = await io.remote('PaymentGateway', 'charge', {
    amountCents,
    methodToken,
    reference: orderId,
  });
  const status = Number((reply || {}).status || 0);
  const body = (reply && reply.body) || {};
  if (status >= 500 || status === 0) return { error: 'Unavailable' };
  if (status === 402 || body.approved === false) return { error: 'PaymentDeclined' };
  if (status < 200 || status >= 300 || !body.paymentRef) return { error: 'Unavailable' };

  const now = new Date().toISOString();
  const ticketKey = 'tickets/' + ticketId + '.txt';
  const order = {
    id: orderId,
    eventId,
    seatId,
    seatLabel: String(seat.label),
    buyerEmail: String(actor.email || ''),
    amountCents,
    paymentRef: String(body.paymentRef),
    ticketId,
    ticketKey: '',
    state: 'paid',
    createdAt: now,
  };
  await io.insert('Order', order);
  await io.update('Seat', seatId, { state: 'sold' });
  await io.queuePublish('ticket_issued', {
    ticketId,
    orderId,
    ticketKey,
    eventId,
    eventName: String(show.name),
    seatLabel: String(seat.label),
    buyerEmail: String(actor.email || ''),
    amountCents,
  });
  await io.release('hold:' + eventId + ':' + seatId);
  return {
    result: {
      orderId,
      ticketId,
      state: 'paid',
      paymentRef: String(body.paymentRef),
      amountCents,
    },
  };
}

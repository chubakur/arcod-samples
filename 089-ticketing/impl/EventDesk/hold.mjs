// A hold is two keys in Redis: the raw claim is the atomic SET NX (one buyer
// wins), the record beside it carries the hold id the checkout must present.
// The claim's ttl is the five-minute clock; a lost claim is a 409.
export async function hold(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const roles = Array.isArray(actor.roles) ? actor.roles : [];
  if (!roles.includes('buyer')) return { error: 'Forbidden' };

  const eventId = String(input.eventId || '');
  const seatId = String(input.seatId || '');
  const show = await io.fetch('Event', eventId);
  if (!show) return { error: 'NotFound' };
  const seat = await io.fetch('Seat', seatId);
  if (!seat || String(seat.eventId) !== eventId) return { error: 'NotFound' };
  if (String(seat.state) !== 'free') return { error: 'Conflict' };

  const holdId = await io.new();
  const expiresAt = new Date(Date.now() + 300 * 1000).toISOString();
  const won = await io.claim('hold:' + eventId + ':' + seatId, 300);
  if (!won) return { error: 'Conflict' };
  await io.set('holdrec:' + eventId + ':' + seatId, {
    holdId,
    buyerEmail: String(actor.email || ''),
    expiresAt,
  });
  return { result: { holdId, eventId, seatId, seatLabel: String(seat.label), expiresAt } };
}

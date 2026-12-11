// The show and its seat rows are one fact: a failure while building the hall
// rolls the event back. Labels are A1..An, and the price is copied onto every
// seat so a later price change cannot re-price a sold ticket.
export async function createEvent(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const roles = Array.isArray(actor.roles) ? actor.roles : [];
  if (!roles.includes('operator')) return { error: 'Forbidden' };

  const name = String(input.name || '').trim();
  const venue = String(input.venue || '').trim();
  const startsAt = String(input.startsAt || '');
  const priceCents = Number(input.priceCents || 0);
  const seatCount = Number(input.seatCount || 0);
  if (name.length < 2 || name.length > 120) return { error: 'Invalid' };
  if (!venue || venue.length > 120) return { error: 'Invalid' };
  if (!Number.isFinite(Date.parse(startsAt))) return { error: 'Invalid' };
  if (!Number.isInteger(priceCents) || priceCents <= 0 || priceCents > 10000000) return { error: 'Invalid' };
  if (!Number.isInteger(seatCount) || seatCount < 1 || seatCount > 40) return { error: 'Invalid' };

  const id = await io.new();
  const now = new Date().toISOString();
  const event = {
    id,
    name,
    venue,
    startsAt: new Date(startsAt).toISOString(),
    priceCents,
    seatCount,
    state: 'on_sale',
    createdAt: now,
  };
  await io.insert('Event', event);
  for (let n = 1; n <= seatCount; n += 1) {
    await io.insert('Seat', {
      id: await io.new(),
      eventId: id,
      label: 'A' + n,
      priceCents,
      state: 'free',
    });
  }
  return { result: event };
}

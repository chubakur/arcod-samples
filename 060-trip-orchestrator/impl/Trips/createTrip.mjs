// The customer edge. Pricing is asked before the row exists, so a bad party
// size or a dead pricing service leaves nothing behind. The seats are not
// touched here: only the flight hold can bind a seat, and its compensation
// gives the seat back.
export async function createTrip(input, io) {
  const actor = await io.actor();
  const offerId = String(input.offerId || '');
  const customerEmail = String(input.customerEmail || '').trim().toLowerCase();
  const guests = Number(input.guests || 0);
  if (!offerId) return { error: 'Invalid' };
  if (!customerEmail) return { error: 'Invalid' };
  if (!Number.isInteger(guests) || guests < 1 || guests > 6) return { error: 'Invalid' };

  const offer = await io.fetch('Offer', offerId);
  if (!offer) return { error: 'NotFound' };
  if (offer.seatsLeft < 1) return { error: 'Conflict' };

  const answer = await io.remote('PricingApi', 'quote', {
    flightCents: offer.flightPriceCents,
    hotelCents: offer.hotelPriceCents,
    guests,
  });
  if (!answer || Number(answer.status) >= 400) return { error: 'Unavailable' };
  const quote = answer.body == null ? answer : answer.body;
  const amountCents = Number(quote.amountCents || 0);
  if (!Number.isInteger(amountCents) || amountCents <= 0) return { error: 'Unavailable' };

  const now = new Date().toISOString();
  const trip = {
    id: await io.new(),
    customerId: actor.id,
    customerEmail,
    offerId,
    destination: offer.destination,
    guests,
    amountCents,
    currency: offer.currency,
    status: 'pending',
    createdAt: now,
    updatedAt: now,
  };
  await io.insert('Trip', trip);
  await io.queuePublish('bookings', { tripId: trip.id });
  return { result: trip };
}

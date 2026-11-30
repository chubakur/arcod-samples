// Pricing belongs to the Python service: the edge forwards the two prices and
// the party size, and stores nothing.
export async function priceTrip(input, io) {
  const offerId = String(input.offerId || '');
  const guests = Number(input.guests || 0);
  if (!offerId) return { error: 'Invalid' };
  if (!Number.isInteger(guests) || guests < 1 || guests > 6) return { error: 'Invalid' };

  const offer = await io.fetch('Offer', offerId);
  if (!offer) return { error: 'NotFound' };

  const answer = await io.remote('PricingApi', 'quote', {
    flightCents: offer.flightPriceCents,
    hotelCents: offer.hotelPriceCents,
    guests,
  });
  if (!answer || Number(answer.status) >= 400) return { error: 'Unavailable' };
  return { result: answer.body == null ? answer : answer.body };
}

// Catalogue maintenance. A duplicate (destination, hotel) is the store's 409.
export async function createOffer(input, io) {
  const destination = String(input.destination || '').trim();
  const hotelName = String(input.hotelName || '').trim();
  const nights = Number(input.nights || 0);
  const flightPriceCents = Number(input.flightPriceCents || 0);
  const hotelPriceCents = Number(input.hotelPriceCents || 0);
  const seats = Number(input.seats || 0);
  const currency = String(input.currency || 'EUR').toUpperCase();

  if (destination.length < 2 || destination.length > 80) return { error: 'Invalid' };
  if (hotelName.length < 2 || hotelName.length > 120) return { error: 'Invalid' };
  if (!Number.isInteger(nights) || nights < 1 || nights > 30) return { error: 'Invalid' };
  if (!Number.isInteger(flightPriceCents) || flightPriceCents < 1000) return { error: 'Invalid' };
  if (!Number.isInteger(hotelPriceCents) || hotelPriceCents < 1000) return { error: 'Invalid' };
  if (!Number.isInteger(seats) || seats < 1 || seats > 50) return { error: 'Invalid' };
  if (currency.length !== 3) return { error: 'Invalid' };

  const id = await io.new();
  try {
    await io.insert('Offer', {
      id,
      destination,
      hotelName,
      nights,
      flightPriceCents,
      hotelPriceCents,
      seatsLeft: seats,
      currency,
    });
  } catch (error) {
    const text = String((error && error.message) || error);
    if (text.includes('Conflict') || text.includes('duplicate') || text.includes('1062') || text.includes('23505')) {
      return { error: 'Conflict' };
    }
    throw error;
  }
  return { result: { id, destination, hotelName, nights, flightPriceCents, hotelPriceCents, seatsLeft: seats, currency } };
}

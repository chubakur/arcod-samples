// Step 2. A hotel that answers 503 makes the step fail; the flight hold is
// then released by the saga's compensation.
export async function holdHotel(input, io) {
  const tripId = String(input.tripId || '');
  if (!tripId) return { error: 'NotFound' };

  const row = await io.fetch('Trip', tripId);
  if (!row) return { error: 'NotFound' };
  if (row.status === 'confirmed') return { result: row };
  if (row.hotelRef) return { result: row };

  const offer = await io.fetch('Offer', row.offerId);
  if (!offer) return { error: 'NotFound' };

  const now = new Date().toISOString();
  try {
    const answer = await io.remote('HotelApi', 'hold', {
      reference: row.id,
      offerId: row.offerId,
      guests: row.guests,
      nights: offer.nights,
    });
    if (!answer || Number(answer.status) >= 400) {
      throw new Error('hotel supplier answered ' + String(answer && answer.status));
    }
    const hold = answer.body == null ? answer : answer.body;
    const updated = await io.update('Trip', tripId, {
      status: 'hotel_held',
      hotelRef: String((hold && hold.ref) || ('HT-' + row.id)),
      updatedAt: now,
    });
    return { result: updated };
  } catch (error) {
    await io.update('Trip', tripId, {
      status: 'failed',
      failReason: 'hotel unavailable: ' + String((error && error.message) || error).slice(0, 200),
      updatedAt: now,
    });
    return { error: 'Unavailable' };
  }
}

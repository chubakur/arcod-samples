// Step 1. The seat is taken from the offer in one guarded store step, then the
// airline hold is requested. A failed hold puts the seat back and fails the
// step, so a retry starts from the same place.
export async function holdFlight(input, io) {
  const tripId = String(input.tripId || '');
  if (!tripId) return { error: 'NotFound' };

  const row = await io.fetch('Trip', tripId);
  if (!row) return { error: 'NotFound' };
  if (row.status === 'confirmed') return { result: row };
  if (row.flightRef) return { result: row };

  const now = new Date().toISOString();
  const offer = await io.fetch('Offer', row.offerId);
  if (!offer) {
    const failed = await io.update('Trip', tripId, { status: 'failed', failReason: 'offer disappeared', updatedAt: now });
    return { error: 'NotFound' };
  }

  const reserved = await io.updateWhere(
    'Offer',
    { id: row.offerId, seatsLeft: { gte: row.guests } },
    { seatsLeft: { inc: -row.guests } },
  );
  if (!reserved || Number(reserved.updated) === 0) {
    await io.update('Trip', tripId, { status: 'failed', failReason: 'sold out', updatedAt: now });
    return { error: 'Conflict' };
  }

  try {
    const answer = await io.remote('FlightApi', 'hold', {
      reference: row.id,
      offerId: row.offerId,
      guests: row.guests,
    });
    if (!answer || Number(answer.status) >= 400) {
      throw new Error('flight supplier answered ' + String(answer && answer.status));
    }
    const hold = answer.body == null ? answer : answer.body;
    const updated = await io.update('Trip', tripId, {
      status: 'flight_held',
      flightRef: String((hold && hold.ref) || ('FL-' + row.id)),
      updatedAt: now,
    });
    return { result: updated };
  } catch (error) {
    await io.updateWhere('Offer', { id: row.offerId }, { seatsLeft: { inc: row.guests } });
    await io.update('Trip', tripId, {
      status: 'failed',
      failReason: 'flight unavailable: ' + String((error && error.message) || error).slice(0, 200),
      updatedAt: now,
    });
    return { error: 'Unavailable' };
  }
}

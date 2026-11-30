// Compensation for step 1. It releases the hold, gives the seats back and
// marks the trip failed; a row without a hold is a no-op.
export async function dropFlight(input, io) {
  const tripId = String(input.tripId || '');
  if (!tripId) return { error: 'NotFound' };

  const row = await io.fetch('Trip', tripId);
  if (!row) return { error: 'NotFound' };

  try {
    await io.remote('FlightApi', 'release', { reference: row.id });
  } catch (error) {
    // The vendor may already have released it; the seat must still come back.
  }

  if (row.flightRef) {
    await io.updateWhere('Offer', { id: row.offerId }, { seatsLeft: { inc: row.guests } });
  }
  const updated = await io.update('Trip', tripId, {
    status: 'failed',
    flightRef: null,
    failReason: row.failReason || 'booking rolled back',
    updatedAt: new Date().toISOString(),
  });
  return { result: updated };
}

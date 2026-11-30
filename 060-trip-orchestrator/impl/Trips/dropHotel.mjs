// Compensation for step 2: release the room. It does not touch the seats —
// dropFlight owns them, and the runner calls it once.
export async function dropHotel(input, io) {
  const tripId = String(input.tripId || '');
  if (!tripId) return { error: 'NotFound' };

  const row = await io.fetch('Trip', tripId);
  if (!row) return { error: 'NotFound' };

  try {
    await io.remote('HotelApi', 'release', { reference: row.id });
  } catch (error) {
    // Idempotent on the vendor side.
  }
  const updated = await io.update('Trip', tripId, {
    status: 'failed',
    hotelRef: null,
    failReason: row.failReason || 'booking rolled back',
    updatedAt: new Date().toISOString(),
  });
  return { result: updated };
}

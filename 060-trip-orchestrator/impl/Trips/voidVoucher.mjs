// Compensation for step 4: the object is removed and the trip goes back to
// failed, so a client cannot read a voucher for a rolled-back trip.
export async function voidVoucher(input, io) {
  const tripId = String(input.tripId || '');
  if (!tripId) return { error: 'NotFound' };

  const row = await io.fetch('Trip', tripId);
  if (!row) return { error: 'NotFound' };
  if (row.voucherKey) {
    try {
      await io.blobDelete(row.voucherKey);
    } catch (error) {
      // A missing object is the expected state after a partial write.
    }
  }
  const updated = await io.update('Trip', tripId, {
    status: 'failed',
    voucherKey: null,
    failReason: row.failReason || 'confirmation rolled back',
    updatedAt: new Date().toISOString(),
  });
  return { result: updated };
}

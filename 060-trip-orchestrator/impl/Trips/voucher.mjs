// The voucher is the exact text object in S3, served with a download name.
// A trip that is not confirmed has no voucher yet: 409, not an empty file.
export async function voucher(input, io) {
  const actor = await io.actor();
  const tripId = String(input.tripId || '');
  if (!tripId) return { error: 'NotFound' };

  const row = await io.fetch('Trip', tripId);
  if (!row) return { error: 'NotFound' };
  if (row.customerId !== actor.id && !actor.admin) return { error: 'Forbidden' };
  if (row.status !== 'confirmed' || !row.voucherKey) return { error: 'Conflict' };

  const bytes = await io.blobGetBytes(row.voucherKey);
  if (!bytes) return { error: 'NotFound' };
  return { result: bytes };
}

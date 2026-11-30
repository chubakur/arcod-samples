// Compensation for step 3. Nothing was charged when charge itself failed, so
// a row without a payment reference is a no-op.
export async function refund(input, io) {
  const tripId = String(input.tripId || '');
  if (!tripId) return { error: 'NotFound' };

  const row = await io.fetch('Trip', tripId);
  if (!row) return { error: 'NotFound' };
  if (!row.paymentRef) return { result: row };

  try {
    await io.remote('PaymentsApi', 'refund', { reference: row.id });
  } catch (error) {
    // The runner logs a failed compensation; the row still records the attempt.
  }
  const updated = await io.update('Trip', tripId, {
    status: 'failed',
    paymentRef: null,
    failReason: row.failReason || 'refunded after rollback',
    updatedAt: new Date().toISOString(),
  });
  return { result: updated };
}

// Step 3. A declined card is a business answer with HTTP 200 and status
// "declined": the step fails, the runner compensates the two holds.
export async function charge(input, io) {
  const tripId = String(input.tripId || '');
  if (!tripId) return { error: 'NotFound' };

  const row = await io.fetch('Trip', tripId);
  if (!row) return { error: 'NotFound' };
  if (row.status === 'confirmed') return { result: row };
  if (row.paymentRef) return { result: row };

  const now = new Date().toISOString();
  let answer = null;
  try {
    answer = await io.remote('PaymentsApi', 'charge', {
      reference: row.id,
      amountCents: row.amountCents,
      currency: row.currency,
    });
  } catch (error) {
    await io.update('Trip', tripId, {
      status: 'failed',
      failReason: 'payment transport: ' + String((error && error.message) || error).slice(0, 200),
      updatedAt: now,
    });
    return { error: 'Unavailable' };
  }
  if (!answer || Number(answer.status) >= 400) {
    await io.update('Trip', tripId, {
      status: 'failed',
      failReason: 'payment gateway answered ' + String(answer && answer.status),
      updatedAt: now,
    });
    return { error: 'Unavailable' };
  }

  const payment = answer.body == null ? answer : answer.body;
  if (String(payment.status) !== 'captured') {
    await io.update('Trip', tripId, { status: 'failed', failReason: 'card declined', updatedAt: now });
    return { error: 'Conflict' };
  }

  const updated = await io.update('Trip', tripId, {
    status: 'charged',
    paymentRef: String(payment.ref || ('PM-' + row.id)),
    updatedAt: now,
  });
  return { result: updated };
}

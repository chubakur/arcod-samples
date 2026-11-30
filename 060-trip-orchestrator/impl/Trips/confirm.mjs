// Step 4. The voucher text goes to S3 first, then the row flips to confirmed.
// The two events are best-effort: a dead queue must not roll back a paid trip,
// and the SQL row remains the source of truth for the dashboard.
export async function confirm(input, io) {
  const tripId = String(input.tripId || '');
  if (!tripId) return { error: 'NotFound' };

  const row = await io.fetch('Trip', tripId);
  if (!row) return { error: 'NotFound' };
  if (row.status === 'confirmed') return { result: row };
  if (row.status !== 'charged') {
    await io.update('Trip', tripId, {
      status: 'failed',
      failReason: row.failReason || 'trip was not charged',
      updatedAt: new Date().toISOString(),
    });
    return { error: 'Conflict' };
  }

  const now = new Date().toISOString();
  const key = 'vouchers/' + row.id + '.txt';
  const text = [
    'TRIP VOUCHER',
    '============',
    'trip:        ' + row.id,
    'customer:    ' + row.customerEmail,
    'destination: ' + row.destination,
    'guests:      ' + String(row.guests),
    'amount:      ' + (row.amountCents / 100).toFixed(2) + ' ' + row.currency,
    'flight hold: ' + String(row.flightRef || '-'),
    'hotel hold:  ' + String(row.hotelRef || '-'),
    'payment:     ' + String(row.paymentRef || '-'),
    'issued:      ' + now,
    '',
  ].join('\n');
  await io.blobPutBytes(key, Buffer.from(text, 'utf8'), 'text/plain');

  const updated = await io.update('Trip', tripId, {
    status: 'confirmed',
    voucherKey: key,
    confirmedAt: now,
    updatedAt: now,
  });

  try {
    await io.queuePublish('payments', { tripId: row.id, amountCents: row.amountCents, day: now.slice(0, 10) });
    await io.queuePublish('notifications', { tripId: row.id });
  } catch (error) {
    console.error('confirm: events were not published for ' + row.id + ': ' + String((error && error.message) || error));
  }
  return { result: updated };
}

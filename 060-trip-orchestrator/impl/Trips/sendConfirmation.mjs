// The letter is its own consumer with its own retries: mail down does not
// undo a confirmed trip. The notifiedAt marker makes a redelivery a no-op.
export async function sendConfirmation(input, io) {
  const tripId = String(input.tripId || '');
  if (!tripId) return { result: { skipped: true } };

  const row = await io.fetch('Trip', tripId);
  if (!row) return { result: { skipped: true } };
  if (row.status !== 'confirmed') return { result: { skipped: true } };
  if (row.notifiedAt) return { result: { skipped: true } };

  await io.mailSend({
    from: 'trips@travel.test',
    to: row.customerEmail,
    subject: 'Trip to ' + row.destination + ' is confirmed',
    text: 'Your trip to ' + row.destination + ' is confirmed.\n'
      + 'trip: ' + row.id + '\n'
      + 'guests: ' + String(row.guests) + '\n'
      + 'amount: ' + (row.amountCents / 100).toFixed(2) + ' ' + row.currency + '\n'
      + 'voucher: /v1/trips/' + row.id + '/voucher\n',
  });
  await io.update('Trip', tripId, { notifiedAt: new Date().toISOString() });
  return { result: { sent: true } };
}

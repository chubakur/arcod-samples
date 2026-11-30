// A bare job has no result to promise, but returning an object makes a skipped
// delivery explicit and keeps the ack path obvious.
export async function notify(input, io) {
  const parcel = await io.fetch('Parcel', String(input.parcelId || ''));
  if (!parcel) return { ok: true, skipped: true };
  if (parcel.notifiedAt) return { ok: true, skipped: true };
  await io.mailSend({
    from: 'ops@parcel.test',
    to: parcel.email,
    subject: 'Parcel ' + parcel.id + ' delivered',
    text: 'Your parcel ' + parcel.id + ' was delivered to zone ' + parcel.zone + '. COD: ' + parcel.codCents + ' cents.',
  });
  await io.update('Parcel', parcel.id, { notifiedAt: new Date().toISOString() });
  return { ok: true, skipped: false };
}

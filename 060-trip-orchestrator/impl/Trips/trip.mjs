// One trip. A stranger gets 403, never a different customer's row.
export async function trip(input, io) {
  const actor = await io.actor();
  const tripId = String(input.tripId || '');
  if (!tripId) return { error: 'NotFound' };

  const row = await io.fetch('Trip', tripId);
  if (!row) return { error: 'NotFound' };
  if (row.customerId !== actor.id && !actor.admin) return { error: 'Forbidden' };
  return { result: row };
}

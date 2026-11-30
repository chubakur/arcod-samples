// Delivered is an action, not a creation: the contract declares 200. The
// event drives the Node mail consumer.
export async function deliver(input, io) {
  const parcel = await io.fetch('Parcel', String(input.id || ''));
  if (!parcel) return { error: 'NotFound' };
  if (parcel.status === 'delivered') return { error: 'Conflict' };
  const at = new Date().toISOString();
  await io.update('Parcel', parcel.id, { status: 'delivered', deliveredAt: at });
  await io.queuePublish('delivered', { parcelId: parcel.id });
  return { result: { ...parcel, status: 'delivered', deliveredAt: at } };
}

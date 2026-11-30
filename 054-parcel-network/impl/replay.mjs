// Test helper: publish a scan for the parcel as it stands. The relay key is
// derived from the parcel, so the write overwrites rather than duplicates.
export async function replay(input, io) {
  const parcel = await io.fetch('Parcel', String(input.id || ''));
  if (!parcel) return { error: 'NotFound' };
  await io.queuePublish('scan', { parcelId: parcel.id, zone: parcel.zone, status: parcel.status });
  return { result: { queued: true } };
}

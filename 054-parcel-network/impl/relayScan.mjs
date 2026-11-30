// The live-position consumer. The kv alias uses io.set: the value goes in
// whole, under the same { b, h } envelope every runtime reads.
export async function relayScan(input, io) {
  const parcelId = String(input.parcelId || '');
  if (!parcelId) return { ok: false };
  const live = {
    zone: String(input.zone || ''),
    status: String(input.status || ''),
    at: new Date().toISOString(),
  };
  await io.set('parcel:' + parcelId + ':live', live);
  return { ok: true };
}

// The row comes from SQL; the live position comes from the kv alias the Go
// relay writes. A parcel with no relay write yet gets live: null.
export async function get(input, io) {
  const parcel = await io.fetch('Parcel', String(input.id || ''));
  if (!parcel) return { error: 'NotFound' };
  const live = await io.get('parcel:' + parcel.id + ':live');
  return { result: { parcel, live: live || null } };
}

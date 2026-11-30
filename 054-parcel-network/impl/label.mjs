// A download is bytes, not JSON: the file clause in the contract sets the
// content-type and the name. The object was written once by create.
export async function label(input, io) {
  const parcel = await io.fetch('Parcel', String(input.id || ''));
  if (!parcel) return { error: 'NotFound' };
  const bytes = await io.blobGetBytes('labels/' + parcel.id + '.txt');
  if (!bytes) return { error: 'NotFound' };
  return { result: bytes };
}

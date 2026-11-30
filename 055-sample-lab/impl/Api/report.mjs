// The report is written by onResult into object storage; this op is the byte
// download, not a JSON wrapper around the text.
export async function report(input, io) {
  const id = String(input.id || '');
  const sample = id ? await io.fetch('Sample', id) : null;
  if (!sample) return { error: 'NotFound' };
  const bytes = await io.blobGetBytes('reports/' + id + '.txt');
  if (!bytes) return { error: 'NotFound' };
  return { result: bytes };
}

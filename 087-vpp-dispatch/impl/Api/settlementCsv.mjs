// The priced CSV is an S3 object; the route answers its bytes with the
// declared media type, not a JSON envelope.
export async function settlementCsv(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const row = await io.fetch('Settlement', String(input.settlementId || ''));
  if (!row) return { error: 'NotFound' };
  const key = String(row.csvKey || '');
  if (!key) return { error: 'NotFound' };
  const bytes = await io.blobGetBytes(key);
  if (!bytes) return { error: 'NotFound' };
  return { result: bytes };
}

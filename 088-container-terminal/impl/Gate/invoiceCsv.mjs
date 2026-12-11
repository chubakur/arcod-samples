// The duty receipt Python wrote is an S3 object; the route answers its bytes
// with the declared media type.
export async function invoiceCsv(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const row = await io.fetch('Invoice', String(input.invoiceId || ''));
  if (!row) return { error: 'NotFound' };
  const bytes = await io.blobGetBytes(String(row.csvKey || ''));
  if (!bytes) return { error: 'NotFound' };
  return { result: bytes };
}

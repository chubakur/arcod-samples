// The receipt is the exact text object in S3. A batch that is not accepted
// has no receipt yet: 409, not an empty file.
export async function receipt(input, io) {
  const actor = await io.actor();
  const batchId = String(input.batchId || '').trim();
  if (!batchId) return { error: 'NotFound' };
  const row = await io.fetch('Batch', batchId);
  if (!row) return { error: 'NotFound' };
  if (row.ownerId !== actor.id && !actor.admin) return { error: 'Forbidden' };
  if (row.phase !== 'accepted' || !row.receiptKey) return { error: 'Conflict' };
  const bytes = await io.blobGetBytes(row.receiptKey);
  if (!bytes) return { error: 'NotFound' };
  return { result: bytes };
}

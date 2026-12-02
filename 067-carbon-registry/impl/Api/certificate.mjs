// The bytes the certify job wrote, not a rendered view. Until that job has
// run the row has no key, and the answer is the declared Unavailable.
export async function certificate(input, io) {
  const actor = await io.actor();
  const retirementId = String(input.retirementId || '');
  const row = await io.remote('LedgerApi', 'retirement', { retirementId });
  if (row.status === 404 || !row.body) return { error: 'NotFound' };
  const view = await io.remote('LedgerApi', 'batch', { batchId: row.body.batchId });
  if (view.status === 404 || !view.body) return { error: 'NotFound' };
  if (!view.body.project || view.body.project.ownerId !== actor.id) return { error: 'Forbidden' };
  if (!row.body.certificateKey) return { error: 'Unavailable' };
  const bytes = await io.blobGetBytes(row.body.certificateKey);
  return { result: Buffer.from(bytes) };
}

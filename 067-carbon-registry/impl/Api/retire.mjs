// A retirement is the irreversible act: the ledger decrements "available"
// under a condition, and this op only then publishes the certificate job.
export async function retire(input, io) {
  const actor = await io.actor();
  const batchId = String(input.batchId || '');
  const beneficiary = String(input.beneficiary || '');
  const view = await io.remote('LedgerApi', 'batch', { batchId });
  if (view.status === 404 || !view.body) return { error: 'NotFound' };
  if (!view.body.project || view.body.project.ownerId !== actor.id) return { error: 'Forbidden' };

  const retired = await io.remote('LedgerApi', 'retire', {
    batchId,
    holder: actor.name || actor.id,
    beneficiary,
    quantity: Number(input.quantity || 0),
    note: String(input.note || ''),
  });
  if (retired.status === 409) return { error: 'Conflict' };
  if (retired.status === 400) return { error: 'Invalid' };
  if (retired.status !== 201 || !retired.body) throw new Error('ledger answered ' + retired.status);

  const at = new Date().toISOString();
  await io.queuePublish('activity', {
    kind: 'retire',
    projectId: view.body.project.id,
    batchId,
    quantity: Number(retired.body.quantity || 0),
    holder: beneficiary,
    at,
  });
  await io.queuePublish('certify', {
    retirementId: retired.body.id,
    projectId: view.body.project.id,
    batchId,
    beneficiary,
    quantity: Number(retired.body.quantity || 0),
  });
  return { result: retired.body };
}

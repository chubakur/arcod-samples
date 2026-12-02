// The async issuance: the ledger allocates the serial block and stores a
// pending row; this op writes the attestation the Go guard will read, then
// publishes the verification job. The HTTP answer is the pending row, not a
// verdict that does not exist yet.
export async function issueBatch(input, io) {
  const actor = await io.actor();
  const projectId = String(input.projectId || '');
  const project = await io.remote('LedgerApi', 'project', { projectId });
  if (project.status === 404 || !project.body) return { error: 'NotFound' };
  if (project.body.ownerId !== actor.id) return { error: 'Forbidden' };

  const issued = await io.remote('LedgerApi', 'issueBatch', {
    projectId,
    vintage: Number(input.vintage || 0),
    quantity: Number(input.quantity || 0),
    holder: actor.name || actor.id,
  });
  if (issued.status === 409) return { error: 'Conflict' };
  if (issued.status === 400) return { error: 'Invalid' };
  if (issued.status !== 201 || !issued.body) throw new Error('ledger answered ' + issued.status);

  const batch = issued.body;
  const text = [
    'CARBON ATTESTATION v1',
    'project: ' + project.body.code,
    'batch: ' + batch.id,
    'vintage: ' + Number(batch.vintage || 0),
    'quantity: ' + Number(batch.quantity || 0),
    'serials: ' + Number(batch.serialStart) + '-' + Number(batch.serialEnd),
    '',
  ].join('\n');
  const attestationKey = 'attestations/' + batch.id + '.txt';
  await io.blobPutBytes(attestationKey, Buffer.from(text, 'utf8'), 'text/plain; charset=utf-8');

  const attached = await io.remote('LedgerApi', 'setAttestation', { batchId: batch.id, attestationKey });
  if (attached.status !== 200 || !attached.body) throw new Error('ledger answered ' + attached.status);

  await io.queuePublish('batch_issue', {
    batchId: batch.id,
    projectId,
    serialStart: Number(batch.serialStart),
    serialEnd: Number(batch.serialEnd),
    attestationKey,
  });
  return { result: attached.body };
}

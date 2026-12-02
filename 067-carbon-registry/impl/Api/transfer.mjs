// The source holder is the signed-in organisation. The ledger performs the
// conditional decrement, so a body cannot overdraw a holding even if two
// transfers race.
export async function transfer(input, io) {
  const actor = await io.actor();
  const batchId = String(input.batchId || '');
  const view = await io.remote('LedgerApi', 'batch', { batchId });
  if (view.status === 404 || !view.body) return { error: 'NotFound' };
  if (!view.body.project || view.body.project.ownerId !== actor.id) return { error: 'Forbidden' };
  if (view.body.batch.status !== 'active') return { error: 'Conflict' };

  const moved = await io.remote('LedgerApi', 'transfer', {
    batchId,
    fromHolder: actor.name || actor.id,
    toHolder: String(input.toHolder || ''),
    quantity: Number(input.quantity || 0),
    note: String(input.note || ''),
  });
  if (moved.status === 409) return { error: 'Conflict' };
  if (moved.status === 400) return { error: 'Invalid' };
  if (moved.status !== 201 || !moved.body) throw new Error('ledger answered ' + moved.status);

  await io.queuePublish('activity', {
    kind: 'transfer',
    projectId: view.body.project.id,
    batchId,
    quantity: Number(moved.body.quantity || 0),
    holder: actor.name || actor.id,
    at: new Date().toISOString(),
  });
  return { result: moved.body };
}

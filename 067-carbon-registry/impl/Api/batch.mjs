// One read of the ledger, with the ownership rule applied at the door.
export async function batch(input, io) {
  const actor = await io.actor();
  const batchId = String(input.batchId || '');
  const answer = await io.remote('LedgerApi', 'batch', { batchId });
  if (answer.status === 404 || !answer.body) return { error: 'NotFound' };
  if (!answer.body.project || answer.body.project.ownerId !== actor.id) return { error: 'Forbidden' };
  return { result: answer.body };
}

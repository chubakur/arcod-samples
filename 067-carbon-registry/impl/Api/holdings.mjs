export async function holdings(input, io) {
  const actor = await io.actor();
  const batchId = String(input.batchId || '');
  const view = await io.remote('LedgerApi', 'batch', { batchId });
  if (view.status === 404 || !view.body) return { error: 'NotFound' };
  if (!view.body.project || view.body.project.ownerId !== actor.id) return { error: 'Forbidden' };
  const answer = await io.remote('LedgerApi', 'holdings', { batchId });
  if (answer.status !== 200 || !answer.body) throw new Error('ledger answered ' + answer.status);
  return { result: answer.body };
}

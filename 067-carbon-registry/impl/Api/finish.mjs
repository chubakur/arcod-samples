// The guard verdict, applied by the system of record and announced once. A
// re-delivered message sees a batch that already left "pending" and returns
// without a second letter.
export async function finish(input, io) {
  const batchId = String(input.batchId || '');
  const verdict = String(input.verdict || '');
  const reason = String(input.reason || '');
  const view = await io.remote('LedgerApi', 'batch', { batchId });
  if (view.status === 404 || !view.body) return { result: { skipped: true } };
  if (view.body.batch.status !== 'pending') return { result: { skipped: true } };

  const applied = await io.remote('LedgerApi', 'activateBatch', { batchId, verdict, reason });
  if (applied.status !== 200 || !applied.body) throw new Error('ledger answered ' + applied.status);

  const project = view.body.project;
  const accepted = verdict === 'verified';
  await io.mailSend({
    from: 'registry@carbon.test',
    to: project.ownerEmail,
    subject: (accepted ? 'Batch verified: ' : 'Batch rejected: ') + project.code + ' #' + batchId.slice(0, 8),
    text: 'Project ' + project.name + ' (' + project.code + ')\n'
      + 'Batch ' + batchId + ' (' + view.body.batch.vintage + ', '
      + view.body.batch.quantity + ' tCO2e, serials '
      + view.body.batch.serialStart + '-' + view.body.batch.serialEnd + ')\n'
      + 'Verdict: ' + verdict + (reason ? ' (' + reason + ')' : '') + '\n'
      + 'Status: ' + applied.body.status + '\n',
  });
  return { result: { status: applied.body.status, verdict } };
}

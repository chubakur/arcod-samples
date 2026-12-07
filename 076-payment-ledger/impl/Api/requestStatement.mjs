export async function requestStatement(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const accountId = String(input.accountId || '');
  const period = String(input.period || '').trim();
  if (!accountId || !/^\d{4}-\d{2}$/.test(period)) return { error: 'Invalid' };
  const row = await io.fetch('Account', accountId);
  if (!row) return { error: 'NotFound' };
  if (row.ownerId !== actor.id) return { error: 'Forbidden' };

  // The statement hand-off is an S3 object, not a queue body: the queue carries
  // the pointer, Python reads the rows from the object store. This is the
  // workaround for the Python SQL migration gap (#110): the Python service
  // declares no sql, so it owns no tables in the shared database.
  const page = await io.find('Entry', { where: { accountId }, limit: 1000 });
  const entries = (page.items || []).filter((entry) => String(entry.createdAt || '').startsWith(period));
  const now = new Date().toISOString();
  const id = await io.new();
  const sourceKey = 'statement-sources/' + id + '.json';
  await io.blobPut(sourceKey, JSON.stringify({ statementId: id, accountId, period, rows: entries }), 'application/json');

  await io.insert('Statement', {
    id,
    accountId,
    period,
    sourceKey,
    blobKey: '',
    rows: 0,
    totalMinor: 0,
    phase: 'requested',
    createdAt: now,
    updatedAt: now,
  });
  await io.queuePublish('statement_requested', { statementId: id, accountId, sourceKey, period, at: now });
  return { result: { id, phase: 'requested' } };
}

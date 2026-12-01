// The CSV was written to S3 by the reconcile job, so the download is one blob
// read and not a rebuild of the report from SQL.
export async function runReport(input, io) {
  const actor = await io.actor();
  const run = await io.fetch('ReconRun', String(input.runId || ''));
  if (!run) return { error: 'NotFound' };
  const account = await io.fetch('Account', run.accountId);
  if (!account || (account.ownerId !== actor.id && !actor.admin)) return { error: 'Forbidden' };
  const bytes = await io.blobGetBytes('reports/' + run.id + '.csv');
  if (!bytes) return { error: 'Unavailable' };
  return bytes;
}

// A run is a background job: the request writes the row and publishes it, the
// job does the SQL matching and the bank calls. A second run for the same
// period while one is queued or running is a conflict.
const PERIOD = /^[0-9]{4}-(0[1-9]|1[0-2])$/;

export async function startReconcile(input, io) {
  const actor = await io.actor();
  const accountId = String(input.accountId || '');
  const period = String(input.period || '').trim();

  if (!PERIOD.test(period)) return { error: 'Invalid' };

  const account = await io.fetch('Account', accountId);
  if (!account) return { error: 'NotFound' };
  if (account.ownerId !== actor.id && !actor.admin) return { error: 'Forbidden' };

  const busy = await io.find('ReconRun', { where: { accountId, period, phase: 'queued' }, limit: 1 });
  if (busy.items.length > 0) return { error: 'Conflict' };
  const running = await io.find('ReconRun', { where: { accountId, period, phase: 'running' }, limit: 1 });
  if (running.items.length > 0) return { error: 'Conflict' };

  const run = {
    id: await io.new(),
    accountId,
    period,
    matched: 0,
    exceptions: 0,
    amountCents: 0,
    phase: 'queued',
    createdAt: new Date().toISOString(),
  };
  await io.insert('ReconRun', run);
  await io.queuePublish('reconcile', { runId: run.id, accountId, period });
  return { result: run };
}

export async function run(input, io) {
  const actor = await io.actor();
  const run = await io.fetch('ReconRun', String(input.runId || ''));
  if (!run) return { error: 'NotFound' };
  const account = await io.fetch('Account', run.accountId);
  if (!account || (account.ownerId !== actor.id && !actor.admin)) return { error: 'Forbidden' };
  return { result: run };
}

// The pipeline is asynchronous, so the smoke test and the dashboard watch the
// rows the consumers write rather than the queue.
export async function transactions(input, io) {
  const actor = await io.actor();
  const accountId = String(input.accountId || '');
  const account = await io.fetch('Account', accountId);
  if (!account) return { error: 'NotFound' };
  if (account.ownerId !== actor.id && !actor.admin) return { error: 'Forbidden' };
  const rows = await io.find('BankTx', { where: { accountId }, limit: 500 });
  return { result: rows.items };
}

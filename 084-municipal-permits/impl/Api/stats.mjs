export async function stats(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const roles = Array.isArray(actor.roles) ? actor.roles : [];
  if (!actor.admin && !roles.includes('clerk')) return { error: 'Forbidden' };
  const applications = await io.count('Application', {});
  const allPage = await io.find('Application', { limit: 200 });
  const rejected = await io.count('Application', { where: { status: 'rejected' } });
  const awaiting = await io.count('Application', { where: { status: 'awaiting_payment' } });
  const rows = (allPage && allPage.items) || [];
  let collected = 0;
  let approved = 0;
  for (const row of rows) {
    collected += Number(row.paidCents || 0);
    if (String(row.status) === 'approved') approved += 1;
  }
  return {
    result: {
      applications,
      approved,
      rejected,
      awaitingPayment: awaiting,
      collectedCents: collected,
    },
  };
}

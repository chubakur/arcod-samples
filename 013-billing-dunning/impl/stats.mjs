export async function stats(input, io) {
  const active = await io.count('Subscription', { where: { status: 'active' } });
  const pastDue = await io.count('Subscription', { where: { status: 'past_due' } });
  const collected = await io.aggregate('Invoice', {
    field: 'amountCents',
    op: 'sum',
    where: { status: 'paid' },
  });
  const failed = await io.aggregate('Invoice', {
    field: 'amountCents',
    op: 'sum',
    where: { status: 'failed' },
  });
  return {
    result: {
      active: Number(active || 0),
      pastDue: Number(pastDue || 0),
      collectedCents: Number(collected || 0),
      failedCents: Number(failed || 0),
    },
  };
}

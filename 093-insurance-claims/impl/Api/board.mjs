export async function board(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const roles = Array.isArray(actor.roles) ? actor.roles : [];
  if (!roles.includes('adjuster') && !roles.includes('auditor')) return { error: 'Forbidden' };
  const policies = await io.count('Policy', { where: {} });
  const claims = await io.count('Claim', { where: {} });
  const payments = await io.count('Payment', { where: {} });
  const paidClaims = await io.count('Claim', { where: { state: 'paid' } });
  const totalReserve = await io.aggregate('Claim', { field: 'reserveCents', op: 'sum', where: {} });
  const totalPaid = await io.aggregate('Claim', { field: 'paidCents', op: 'sum', where: {} });
  const metrics = await io.olapSelect('LossMetric', {
    where: {},
    metrics: [{ name: 'n', op: 'count', field: 'id' }],
  });
  return {
    result: {
      policies: Number(policies || 0),
      claims: Number(claims || 0),
      payments: Number(payments || 0),
      paidClaims: Number(paidClaims || 0),
      totalReserveCents: Number(totalReserve || 0),
      totalPaidCents: Number(totalPaid || 0),
      metrics: Number(((metrics || [])[0] || {}).n || 0),
    },
  };
}

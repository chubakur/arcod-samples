export async function analytics(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const roles = Array.isArray(actor.roles) ? actor.roles : [];
  if (!actor.admin && !roles.includes('operator')) return { error: 'Forbidden' };
  const period = String(input.period || '').trim();
  if (!/^\d{4}-\d{2}$/.test(period)) return { error: 'Invalid' };

  const rows = await io.olapSelect('EnergyEvent', {
    where: { operatorId: String(actor.id), period },
    metrics: [
      { name: 'sessions', op: 'count', field: 'sessionId', distinct: true },
      { name: 'energyWh', op: 'sum', field: 'energyWh' },
      { name: 'amountCents', op: 'sum', field: 'priceCents' },
    ],
  });
  const row = (rows || [])[0] || {};
  return {
    result: {
      period,
      sessions: Number(row.sessions || 0),
      energyWh: Number(row.energyWh || 0),
      amountCents: Number(row.amountCents || 0),
    },
  };
}

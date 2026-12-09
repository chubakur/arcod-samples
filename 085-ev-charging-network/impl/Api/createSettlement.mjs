// Only the operator's own completed sessions enter the statement. The keys are
// manifest paths, so Python re-reads the same bytes the auditor saw.
export async function createSettlement(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const roles = Array.isArray(actor.roles) ? actor.roles : [];
  if (!actor.admin && !roles.includes('operator')) return { error: 'Forbidden' };
  const period = String(input.period || '').trim();
  if (!/^\d{4}-\d{2}$/.test(period)) return { error: 'Invalid' };

  const page = await io.find('Session', {
    where: { operatorId: String(actor.id), status: { in: ['completed', 'settled'] } },
    order: 'createdAt asc',
    limit: 500,
  });
  const rows = ((page && page.items) || []).filter(
    (row) => String(row.endedAt || '').slice(0, 7) === period && String(row.manifestKey || '') !== '',
  );
  if (rows.length === 0) return { error: 'Invalid' };

  const keys = rows.map((row) => String(row.manifestKey));
  const id = await io.new();
  const now = new Date().toISOString();
  await io.insert('Invoice', {
    id,
    operatorId: String(actor.id),
    operatorEmail: String(actor.email || ''),
    period,
    sessions: rows.length,
    energyWh: 0,
    amountCents: 0,
    status: 'building',
    csvKey: '',
    createdAt: now,
  });
  await io.queuePublish('settlement_requested', {
    invoiceId: id,
    operatorId: String(actor.id),
    period,
    keys,
  });
  return { result: { id, period, status: 'building' } };
}

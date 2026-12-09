export async function stats(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const roles = Array.isArray(actor.roles) ? actor.roles : [];
  if (!actor.admin && !roles.includes('operator')) return { error: 'Forbidden' };

  const stations = await io.count('Station', { where: { operatorId: String(actor.id) } });
  const sessions = await io.count('Session', { where: { operatorId: String(actor.id) } });
  const matched = await io.count('Cdr', { where: { status: 'matched' } });
  const disputed = await io.count('Cdr', { where: { status: 'disputed' } });
  const page = await io.find('Session', { where: { operatorId: String(actor.id) }, limit: 500 });
  let energy = 0;
  for (const row of (page && page.items) || []) energy += Number(row.energyWh || 0);
  return { result: { stations, sessions, matchedCdrs: matched, disputedCdrs: disputed, energyWh: energy } };
}

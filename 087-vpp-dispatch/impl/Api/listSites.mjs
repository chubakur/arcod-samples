// The operator's fleet list. The key digest never leaves the database.
export async function listSites(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const roles = Array.isArray(actor.roles) ? actor.roles : [];
  if (!roles.includes('operator')) return { error: 'Forbidden' };
  const page = await io.find('Site', { limit: 100 });
  const items = ((page && page.items) || []).map((row) => ({
    id: String(row.id),
    code: String(row.code),
    name: String(row.name),
    kind: String(row.kind),
    capacityKw: Number(row.capacityKw || 0),
    tariffCentsPerKwh: Number(row.tariffCentsPerKwh || 0),
    ownerEmail: String(row.ownerEmail || ''),
    planKey: String(row.planKey || ''),
    state: String(row.state || ''),
    createdAt: String(row.createdAt || ''),
  }));
  const total = await io.count('Site', { where: {} });
  return { result: { items, total } };
}

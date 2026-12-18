// Admin registers a pharmacy branch. The code is the human key used in
// reports and mail; counters start at zero.
export async function registerBranch(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const roles = Array.isArray(actor.roles) ? actor.roles : [];
  if (!roles.includes('admin')) return { error: 'Forbidden' };
  const name = String(input.name || '').trim();
  const code = String(input.code || '').trim().toUpperCase();
  const city = String(input.city || '').trim();
  if (name.length < 2 || name.length > 100) return { error: 'Invalid' };
  if (!/^[A-Z]{3}$/.test(code)) return { error: 'Invalid' };
  if (city.length < 2 || city.length > 80) return { error: 'Invalid' };
  const duplicate = await io.find('Branch', { where: { code }, limit: 1 });
  const rows = Array.isArray(duplicate) ? duplicate : ((duplicate && duplicate.items) || []);
  if (rows.length > 0) return { error: 'Conflict' };
  const id = await io.new();
  const now = new Date().toISOString();
  const row = {
    id,
    code,
    name,
    city,
    dispensed: 0,
    returned: 0,
    copayCents: 0,
    coveredCents: 0,
    createdAt: now,
    updatedAt: now,
  };
  await io.insert('Branch', row);
  return { result: row };
}

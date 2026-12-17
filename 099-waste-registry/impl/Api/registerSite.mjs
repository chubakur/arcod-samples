// Registers a landfill site with its daily weight quota, accepted waste
// classes and tariff, and snapshots the permit to S3 for Go Inspector.
export async function registerSite(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const roles = Array.isArray(actor.roles) ? actor.roles : [];
  if (!roles.includes('regulator') && !roles.includes('admin')) return { error: 'Forbidden' };
  const name = String(input.name || '').trim();
  const code = String(input.code || '').trim().toUpperCase();
  const dailyLimitKg = Number(input.dailyLimitKg);
  const acceptedClasses = String(input.acceptedClasses || '').trim().toUpperCase();
  const priceCentsPerKg = Number(input.priceCentsPerKg);
  if (name.length < 2 || name.length > 100) return { error: 'Invalid' };
  if (!/^[A-Z]{3}$/.test(code)) return { error: 'Invalid' };
  if (!Number.isInteger(dailyLimitKg) || dailyLimitKg < 1 || dailyLimitKg > 1000000) return { error: 'Invalid' };
  if (!/^[A-C](,[A-C]){0,2}$/.test(acceptedClasses)) return { error: 'Invalid' };
  if (!Number.isInteger(priceCentsPerKg) || priceCentsPerKg < 1 || priceCentsPerKg > 10000) return { error: 'Invalid' };
  const duplicate = await io.find('Site', { where: { code }, limit: 1 });
  const rows = Array.isArray(duplicate) ? duplicate : ((duplicate && duplicate.items) || []);
  if (rows.length > 0) return { error: 'Conflict' };
  const id = await io.new();
  const now = new Date().toISOString();
  const row = {
    id,
    code,
    name,
    dailyLimitKg,
    acceptedClasses,
    priceCentsPerKg,
    manifests: 0,
    acceptedKg: 0,
    rejectedKg: 0,
    feeCents: 0,
    createdAt: now,
    updatedAt: now,
  };
  await io.insert('Site', row);
  const snapshot = {
    id,
    code,
    name,
    dailyLimitKg,
    acceptedClasses,
    priceCentsPerKg,
  };
  await io.blobPut('sites/' + id + '.json', JSON.stringify(snapshot), 'application/json');
  return { result: row };
}

// A hauler is keyed by the Keycloak subject. The licence number, expiry date
// and allowed waste classes are used later by the manifest gate and Inspector.
export async function registerCarrier(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const roles = Array.isArray(actor.roles) ? actor.roles : [];
  if (!roles.includes('carrier')) return { error: 'Forbidden' };
  const name = String(input.name || '').trim();
  const code = String(input.code || '').trim().toUpperCase();
  const licenseNo = String(input.licenseNo || '').trim().toUpperCase();
  const licenseUntil = String(input.licenseUntil || '').trim();
  const classes = String(input.classes || '').trim().toUpperCase();
  if (name.length < 2 || name.length > 100) return { error: 'Invalid' };
  if (!/^[A-Z0-9]{2,3}$/.test(code)) return { error: 'Invalid' };
  if (!/^LIC-[0-9]{4}-[0-9]{3,6}$/.test(licenseNo)) return { error: 'Invalid' };
  if (!/^\d{4}-\d{2}-\d{2}$/.test(licenseUntil)) return { error: 'Invalid' };
  if (!/^[A-C](,[A-C]){0,2}$/.test(classes)) return { error: 'Invalid' };
  const id = String(actor.id || '');
  if (!id) return { error: 'Invalid' };
  const existing = await io.fetch('Carrier', id);
  if (existing) return { error: 'Conflict' };
  const duplicate = await io.find('Carrier', { where: { code }, limit: 1 });
  const rows = Array.isArray(duplicate) ? duplicate : ((duplicate && duplicate.items) || []);
  if (rows.length > 0) return { error: 'Conflict' };
  const now = new Date().toISOString();
  const row = {
    id,
    code,
    name,
    licenseNo,
    licenseUntil,
    classes,
    email: String(actor.email || '').toLowerCase(),
    createdAt: now,
    updatedAt: now,
  };
  await io.insert('Carrier', row);
  return { result: row };
}

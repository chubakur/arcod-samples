// The operator onboards a site. The day-ahead nomination is sealed into S3 at
// creation, and the meter key is answered exactly once: the row keeps sha256.
export async function registerSite(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const roles = Array.isArray(actor.roles) ? actor.roles : [];
  if (!roles.includes('operator')) return { error: 'Forbidden' };
  const code = String(input.code || '').trim().toUpperCase();
  const name = String(input.name || '').trim();
  const kind = String(input.kind || '').trim();
  const capacityKw = Number(input.capacityKw || 0);
  const tariff = Number(input.tariffCentsPerKwh || 0);
  const ownerEmail = String(input.ownerEmail || '').trim();
  if (!code || !name || !ownerEmail) return { error: 'Invalid' };
  if (kind !== 'battery' && kind !== 'load') return { error: 'Invalid' };
  if (!Number.isInteger(capacityKw) || capacityKw <= 0 || capacityKw > 100000) return { error: 'Invalid' };
  if (!Number.isInteger(tariff) || tariff <= 0 || tariff > 1000) return { error: 'Invalid' };

  const id = await io.new();
  const siteKey = 'vpp_' + id + '_' + String(await io.new());
  const keyHash = await io.digest('sha256', siteKey);
  const planKey = 'plans/' + id + '.json';
  const setpointsKw = [];
  for (let hour = 0; hour < 24; hour += 1) setpointsKw.push(2 + (hour % 6));
  await io.blobPut(planKey, JSON.stringify({ siteId: id, code, setpointsKw }), 'application/json');
  const now = new Date().toISOString();
  await io.insert('Site', {
    id,
    code,
    name,
    kind,
    capacityKw,
    tariffCentsPerKwh: tariff,
    keyHash,
    ownerEmail,
    planKey,
    state: 'active',
    createdAt: now,
  });
  return {
    result: {
      site: { id, code, name, kind, capacityKw, tariffCentsPerKwh: tariff, ownerEmail, planKey, state: 'active', createdAt: now },
      siteKey,
    },
  };
}

// A tenant is one paying workspace. The edge owns the Postgres row and the two
// Redis limits the Go meter compares against; the plan table lives in code so a
// new plan is one line, not a migration.
const PLANS = {
  starter: { apiCalls: 100000, storageGb: 5 },
  growth: { apiCalls: 1000000, storageGb: 50 },
  scale: { apiCalls: 10000000, storageGb: 500 },
};
const SLUG = /^[a-z0-9][a-z0-9-]{1,38}[a-z0-9]$/;
const REGION = /^[a-z]{2}$/;

export async function createTenant(input, io) {
  const actor = await io.actor();
  const name = String(input.name || '').trim();
  const slug = String(input.slug || '').trim().toLowerCase();
  const plan = String(input.plan || '').trim().toLowerCase();
  const ownerEmail = String(input.ownerEmail || '').trim().toLowerCase();
  const region = String(input.region || 'eu').trim().toLowerCase();
  const seatLimit = Number(input.seatLimit);

  if (!name || name.length > 120) return { error: 'Invalid' };
  if (!SLUG.test(slug)) return { error: 'Invalid' };
  if (!PLANS[plan]) return { error: 'Invalid' };
  if (!ownerEmail || !ownerEmail.includes('@') || ownerEmail.length > 160) return { error: 'Invalid' };
  if (!REGION.test(region)) return { error: 'Invalid' };
  if (!Number.isInteger(seatLimit) || seatLimit < 1 || seatLimit > 5000) return { error: 'Invalid' };

  const existing = await io.find('Tenant', { where: { slug }, limit: 1 });
  if (existing.items.length > 0) return { error: 'Conflict' };

  const tenant = {
    id: await io.new(),
    slug,
    name,
    ownerId: actor.id,
    ownerEmail,
    plan,
    seatLimit,
    region,
    status: 'active',
    createdAt: new Date().toISOString(),
  };
  await io.insert('Tenant', tenant);
  await io.set('limit:' + tenant.id + ':apiCalls', String(PLANS[plan].apiCalls));
  await io.set('limit:' + tenant.id + ':storageGb', String(PLANS[plan].storageGb));
  await io.queuePublish('audit', { tenantId: tenant.id, action: 'tenant.created' });
  return { result: tenant };
}

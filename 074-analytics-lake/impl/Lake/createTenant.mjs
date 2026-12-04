// A tenant and its key. The demo seeds tenants over HTTP; production puts the
// same operation behind the identity provider.
export async function createTenant(input, io) {
  const name = String(input.name || '').trim();
  const email = String(input.contactEmail || '').trim();
  const plan = String(input.plan || 'free').trim();
  if (!name || !email) return { error: 'Invalid' };

  const id = await io.new();
  const apiKey = 'ak_' + id.replace(/-/g, '').slice(0, 24);
  const now = new Date().toISOString();
  const row = {
    id,
    name,
    apiKey,
    contactEmail: email,
    plan,
    eventCount: 0,
    lastBatchId: '',
    digestKey: '',
    createdAt: now,
  };
  await io.insert('Tenant', row);
  return { result: { id, name, apiKey } };
}

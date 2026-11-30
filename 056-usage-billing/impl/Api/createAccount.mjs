// A slug is the tenant's public handle, so a duplicate is a conflict, not a
// second row. The row status is assigned after the literal: check reads a
// literal `status: '...'` in a body as an HTTP outcome name (A097, arcod#70).
const PLANS = new Set(['starter', 'growth', 'scale']);

export async function createAccount(input, io) {
  const slug = String(input.slug || '').trim().toLowerCase();
  const name = String(input.name || '').trim();
  const email = String(input.email || '').trim();
  const plan = String(input.plan || 'starter').trim().toLowerCase();

  if (!/^[a-z0-9][a-z0-9-]{2,30}$/.test(slug)) return { error: 'Invalid' };
  if (!name || name.length > 120) return { error: 'Invalid' };
  if (!/^[^@\s]+@[^@\s]+\.[^@\s]+$/.test(email)) return { error: 'Invalid' };
  if (!PLANS.has(plan)) return { error: 'Invalid' };

  const found = await io.find('Account', { where: { slug }, limit: 1 });
  if (found.items.length > 0) return { error: 'Conflict' };

  const account = {
    id: await io.new(),
    slug,
    name,
    email,
    plan,
    createdAt: new Date().toISOString(),
  };
  account.status = 'active';
  await io.insert('Account', account);
  return { result: account };
}

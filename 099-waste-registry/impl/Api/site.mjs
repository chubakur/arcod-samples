export async function site(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const roles = Array.isArray(actor.roles) ? actor.roles : [];
  const allowed = roles.includes('carrier') || roles.includes('regulator') || roles.includes('admin');
  if (!allowed) return { error: 'Forbidden' };
  const siteId = String(input.siteId || '').trim();
  if (!siteId) return { error: 'Invalid' };
  const row = await io.fetch('Site', siteId);
  if (!row) return { error: 'NotFound' };
  return { result: row };
}

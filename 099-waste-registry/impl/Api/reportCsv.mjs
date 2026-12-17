export async function reportCsv(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const roles = Array.isArray(actor.roles) ? actor.roles : [];
  if (!roles.includes('regulator') && !roles.includes('admin')) return { error: 'Forbidden' };
  const siteId = String(input.siteId || '').trim();
  if (!siteId) return { error: 'Invalid' };
  const site = await io.fetch('Site', siteId);
  if (!site) return { error: 'NotFound' };
  const bytes = await io.blobGetBytes('reports/' + siteId + '.csv');
  if (!bytes || bytes.length === 0) return { error: 'NotFound' };
  return { result: bytes };
}

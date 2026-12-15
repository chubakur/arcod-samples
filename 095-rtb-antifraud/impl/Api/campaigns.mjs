export async function campaigns(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const roles = Array.isArray(actor.roles) ? actor.roles : [];
  const admin = roles.includes('admin') || Boolean(actor.admin);
  if (!admin && !roles.includes('advertiser')) return { error: 'Forbidden' };
  const page = admin
    ? await io.find('Campaign', { order: 'createdAt desc', limit: 100 })
    : await io.find('Campaign', { where: { advertiserId: String(actor.id || '') }, order: 'createdAt desc', limit: 100 });
  const rows = Array.isArray(page) ? page : ((page && page.items) || []);
  return { result: rows };
}

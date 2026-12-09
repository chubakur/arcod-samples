export async function cdrs(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const roles = Array.isArray(actor.roles) ? actor.roles : [];
  if (!actor.admin && !roles.includes('operator')) return { error: 'Forbidden' };
  const page = await io.find('Cdr', { order: 'createdAt desc', limit: 50 });
  const items = (page && page.items) || [];
  const total = await io.count('Cdr', {});
  return { result: { items, total } };
}

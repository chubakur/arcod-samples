export async function statements(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const roles = Array.isArray(actor.roles) ? actor.roles : [];
  if (!roles.includes('distributor') && !roles.includes('accountant')) return { error: 'Forbidden' };

  const period = String(input.period || '');
  const page = await io.find('Statement', {
    where: { period },
    order: 'amountCents desc',
    limit: 200,
  });
  const rows = Array.isArray(page) ? page : ((page && page.items) || []);
  return { result: rows };
}

function actRowsOf(found) {
  return Array.isArray(found) ? found : ((found && found.items) || []);
}

export async function act(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const roles = Array.isArray(actor.roles) ? actor.roles : [];
  if (!roles.includes('admin')) return { error: 'Forbidden' };
  const day = String(input.day || '').trim();
  if (!/^\d{4}-\d{2}-\d{2}$/.test(day)) return { error: 'Invalid' };
  const rows = actRowsOf(await io.find('Act', { where: { day }, limit: 1 }));
  if (rows.length === 0) return { error: 'NotFound' };
  return { result: rows[0] };
}

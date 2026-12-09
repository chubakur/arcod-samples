export async function session(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const sessionId = String(input.sessionId || '');
  const row = await io.fetch('Session', sessionId);
  if (!row) return { error: 'NotFound' };
  const roles = Array.isArray(actor.roles) ? actor.roles : [];
  const staff = actor.admin || roles.includes('operator');
  if (String(row.startedBy) !== String(actor.id) && !staff) return { error: 'Forbidden' };
  return { result: row };
}

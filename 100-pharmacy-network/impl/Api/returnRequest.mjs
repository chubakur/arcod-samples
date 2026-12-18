export async function returnRequest(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const roles = Array.isArray(actor.roles) ? actor.roles : [];
  if (!roles.includes('pharmacist') && !roles.includes('admin')) return { error: 'Forbidden' };
  const returnId = String(input.returnId || '').trim();
  if (!returnId) return { error: 'Invalid' };
  const row = await io.fetch('ReturnRequest', returnId);
  if (!row) return { error: 'NotFound' };
  return { result: row };
}

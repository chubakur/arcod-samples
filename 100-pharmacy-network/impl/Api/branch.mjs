export async function branch(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const roles = Array.isArray(actor.roles) ? actor.roles : [];
  if (!roles.includes('pharmacist') && !roles.includes('admin')) return { error: 'Forbidden' };
  const branchId = String(input.branchId || '').trim();
  if (!branchId) return { error: 'Invalid' };
  const row = await io.fetch('Branch', branchId);
  if (!row) return { error: 'NotFound' };
  return { result: row };
}

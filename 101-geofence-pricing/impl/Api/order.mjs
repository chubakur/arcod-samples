export async function order(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const roles = Array.isArray(actor.roles) ? actor.roles : [];
  if (!roles.includes('dispatcher') && !roles.includes('admin')) return { error: 'Forbidden' };
  const orderId = String(input.orderId || '').trim();
  if (!orderId) return { error: 'Invalid' };
  const row = await io.fetch('Order', orderId);
  if (!row) return { error: 'NotFound' };
  return { result: row };
}
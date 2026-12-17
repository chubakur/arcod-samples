export async function registerAirport(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const roles = Array.isArray(actor.roles) ? actor.roles : [];
  if (!roles.includes('coordinator') && !roles.includes('admin')) return { error: 'Forbidden' };
  const name = String(input.name || '').trim();
  const code = String(input.code || '').trim().toUpperCase();
  const capacityPerHour = Number(input.capacityPerHour);
  const curfewStart = Number(input.curfewStart);
  const curfewEnd = Number(input.curfewEnd);
  if (name.length < 2 || name.length > 100) return { error: 'Invalid' };
  if (!/^[A-Z]{3}$/.test(code)) return { error: 'Invalid' };
  if (!Number.isInteger(capacityPerHour) || capacityPerHour < 1 || capacityPerHour > 20) return { error: 'Invalid' };
  if (!Number.isInteger(curfewStart) || curfewStart < 0 || curfewStart > 23) return { error: 'Invalid' };
  if (!Number.isInteger(curfewEnd) || curfewEnd < 0 || curfewEnd > 23) return { error: 'Invalid' };
  if (curfewStart === curfewEnd) return { error: 'Invalid' };
  const duplicate = await io.find('Airport', { where: { code }, limit: 1 });
  const rows = Array.isArray(duplicate) ? duplicate : ((duplicate && duplicate.items) || []);
  if (rows.length > 0) return { error: 'Conflict' };
  const id = await io.new();
  const now = new Date().toISOString();
  const row = { id, code, name, capacityPerHour, curfewStart, curfewEnd, createdAt: now };
  await io.insert('Airport', row);
  return { result: row };
}

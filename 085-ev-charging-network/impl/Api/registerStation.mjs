// Only an operator registers a station. The price is an integer in cents per
// kWh; the status starts available and no caller can set it.
const CONNECTORS = ['CCS2', 'CHAdeMO', 'Type2'];

export async function registerStation(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const roles = Array.isArray(actor.roles) ? actor.roles : [];
  if (!actor.admin && !roles.includes('operator')) return { error: 'Forbidden' };

  const name = String(input.name || '').trim();
  const address = String(input.address || '').trim();
  const powerKw = Number(input.powerKw || 0);
  const price = Number(input.priceCentsPerKwh || 0);
  const connector = String(input.connector || '');
  if (name.length < 2 || address.length < 5) return { error: 'Invalid' };
  if (!Number.isInteger(powerKw) || powerKw < 1 || powerKw > 350) return { error: 'Invalid' };
  if (!Number.isInteger(price) || price < 1 || price > 500) return { error: 'Invalid' };
  if (!CONNECTORS.includes(connector)) return { error: 'Invalid' };

  const id = await io.new();
  const now = new Date().toISOString();
  await io.insert('Station', {
    id,
    operatorId: String(actor.id),
    operatorEmail: String(actor.email || ''),
    name,
    address,
    powerKw,
    priceCentsPerKwh: price,
    connector,
    status: 'available',
    createdAt: now,
    updatedAt: now,
  });
  return { result: { id, name, status: 'available' } };
}

// Registers a drug with its GTIN (14 digits, GS1 check digit), price and
// insurance coverage flag. GTIN is repeated by Labeler against the marking code.
function drugGtinValid(gtin) {
  if (!/^[0-9]{14}$/.test(gtin)) return false;
  let sum = 0;
  for (let i = 0; i < 13; i += 1) {
    const weight = ((12 - i) % 2 === 0) ? 3 : 1;
    sum += Number(gtin[i]) * weight;
  }
  const check = (10 - (sum % 10)) % 10;
  return check === Number(gtin[13]);
}

export async function registerDrug(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const roles = Array.isArray(actor.roles) ? actor.roles : [];
  if (!roles.includes('admin')) return { error: 'Forbidden' };
  const sku = String(input.sku || '').trim().toUpperCase();
  const gtin = String(input.gtin || '').trim();
  const name = String(input.name || '').trim();
  const priceCents = Number(input.priceCents);
  if (!/^[A-Z]{3}-[0-9]{3}$/.test(sku)) return { error: 'Invalid' };
  if (!drugGtinValid(gtin)) return { error: 'Invalid' };
  if (name.length < 2 || name.length > 100) return { error: 'Invalid' };
  if (!Number.isInteger(priceCents) || priceCents < 1 || priceCents > 1000000) return { error: 'Invalid' };
  if (typeof input.insuranceCovered !== 'boolean') return { error: 'Invalid' };
  const duplicate = await io.find('Drug', { where: { sku }, limit: 1 });
  const rows = Array.isArray(duplicate) ? duplicate : ((duplicate && duplicate.items) || []);
  if (rows.length > 0) return { error: 'Conflict' };
  const id = await io.new();
  const now = new Date().toISOString();
  const row = {
    id,
    sku,
    gtin,
    name,
    priceCents,
    insuranceCovered: input.insuranceCovered,
    createdAt: now,
  };
  await io.insert('Drug', row);
  return { result: row };
}

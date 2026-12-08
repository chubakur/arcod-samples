export async function createDeclaration(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const importer = String(input.importer || '').trim();
  const originCountry = String(input.originCountry || '').trim().toUpperCase();
  const incoterm = String(input.incoterm || 'DAP').trim().toUpperCase();
  const currency = String(input.currency || 'EUR').trim().toUpperCase();
  if (!importer || originCountry.length !== 2 || !incoterm || currency.length !== 3) {
    return { error: 'Invalid' };
  }
  const id = await io.new();
  const now = new Date().toISOString();
  await io.insert('Declaration', {
    id,
    brokerId: actor.id,
    brokerEmail: String(actor.email || ''),
    importer,
    originCountry,
    incoterm,
    currency,
    lines: 0,
    valueCents: 0,
    dutyCents: 0,
    vatCents: 0,
    riskScore: 0,
    status: 'draft',
    entryNumber: '',
    note: '',
    createdAt: now,
    updatedAt: now,
  });
  return { result: { id, status: 'draft', lines: 0 } };
}

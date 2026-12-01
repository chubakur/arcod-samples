// One account per IBAN. The owner comes from the token, so a caller can never
// create an account in someone else's name.
const IBAN = /^[A-Z]{2}[0-9A-Z]{10,30}$/;
const ACCOUNT_CCY = /^[A-Z]{3}$/;

export async function createAccount(input, io) {
  const actor = await io.actor();
  const name = String(input.name || '').trim();
  const iban = String(input.iban || '').replace(/\s+/g, '').toUpperCase();
  const currency = String(input.currency || '').trim().toUpperCase();
  const ownerEmail = String(input.ownerEmail || '').trim().toLowerCase();

  if (!name || name.length > 120) return { error: 'Invalid' };
  if (!IBAN.test(iban)) return { error: 'Invalid' };
  if (!ACCOUNT_CCY.test(currency)) return { error: 'Invalid' };
  if (!ownerEmail || !ownerEmail.includes('@') || ownerEmail.length > 160) return { error: 'Invalid' };

  const existing = await io.find('Account', { where: { iban }, limit: 1 });
  if (existing.items.length > 0) return { error: 'Conflict' };

  const account = {
    id: await io.new(),
    name,
    iban,
    currency,
    ownerId: actor.id,
    ownerEmail,
    phase: 'active',
    createdAt: new Date().toISOString(),
  };
  await io.insert('Account', account);
  return { result: account };
}

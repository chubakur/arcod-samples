// HR creates an employee. The username is the Keycloak preferred_username, so
// the employee can later read their own payslips without a client-supplied id.
const USERNAME = /^[a-z0-9][a-z0-9._-]{2,40}$/;
const COUNTRY = /^[A-Z]{2}$/;

export async function createEmployee(input, io) {
  const name = String(input.name || '').trim();
  const username = String(input.username || '').trim().toLowerCase();
  const email = String(input.email || '').trim().toLowerCase();
  const country = String(input.country || '').trim().toUpperCase();
  const iban = String(input.iban || '').replace(/\s+/g, '').toUpperCase();
  const base = Number(input.baseSalaryCents);

  if (!name || name.length > 120) return { error: 'Invalid' };
  if (!USERNAME.test(username)) return { error: 'Invalid' };
  if (!email || email.length > 160 || !email.includes('@')) return { error: 'Invalid' };
  if (!COUNTRY.test(country)) return { error: 'Invalid' };
  if (!iban || iban.length < 5 || iban.length > 40) return { error: 'Invalid' };
  if (!Number.isInteger(base) || base < 1000 || base > 100000000) return { error: 'Invalid' };

  const existing = await io.find('Employee', { where: { username }, limit: 1 });
  if (existing.items.length > 0) return { error: 'Conflict' };

  const row = {
    id: await io.new(),
    username,
    name,
    email,
    country,
    iban,
    baseSalaryCents: base,
    active: true,
    createdAt: new Date().toISOString(),
  };
  await io.insert('Employee', row);
  return { result: row };
}

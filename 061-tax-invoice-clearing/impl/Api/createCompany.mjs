// A company is the tenant of one tax id. The VAT rate is not a constant in
// this body: Python owns the country table, and an unknown country is a 400
// before a row exists.
const COUNTRY = /^[A-Z]{2}$/;
const CURRENCY = /^[A-Z]{3}$/;

export async function createCompany(input, io) {
  const actor = await io.actor();
  const name = String(input.name || '').trim();
  const taxId = String(input.taxId || '').trim();
  const email = String(input.email || '').trim().toLowerCase();
  const country = String(input.country || '').trim().toUpperCase();
  const currency = String(input.currency || 'EUR').trim().toUpperCase(); // default literals are not applied by the runtime (#83)

  if (!name || name.length > 120) return { error: 'Invalid' };
  if (!taxId || taxId.length > 60) return { error: 'Invalid' };
  if (!email || email.length > 160 || !email.includes('@')) return { error: 'Invalid' };
  if (!COUNTRY.test(country)) return { error: 'Invalid' };
  if (!CURRENCY.test(currency)) return { error: 'Invalid' };

  // io.remote throws on a 4xx instead of returning {status, body}; the
  // Python desk uses Invalid for an unknown country.
  let answer;
  try {
    answer = await io.remote('TaxDeskApi', 'rate', { country });
  } catch (error) {
    const message = String((error && error.message) || error);
    return { error: message.includes(' 400 ') || message.includes('failed: 400') ? 'Invalid' : 'Unavailable' };
  }
  if (!answer) return { error: 'Unavailable' };
  if (Number(answer.status) >= 500) return { error: 'Unavailable' };
  if (Number(answer.status) >= 400) return { error: 'Invalid' };
  const body = answer.body == null ? answer : answer.body;
  const rateBps = Number(body.rateBps);
  if (!Number.isInteger(rateBps) || rateBps < 0 || rateBps > 5000) return { error: 'Unavailable' };

  const existing = await io.find('Company', { where: { taxId }, limit: 1 });
  if (existing.items.length > 0) return { error: 'Conflict' };

  const company = {
    id: await io.new(),
    ownerId: actor.id,
    name,
    taxId,
    email,
    country,
    vatRateBps: rateBps,
    currency,
    createdAt: new Date().toISOString(),
  };
  await io.insert('Company', company);
  return { result: company };
}

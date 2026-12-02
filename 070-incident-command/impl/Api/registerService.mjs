// The token exists in the reply exactly once. The ledger gets the scrypt
// record (hash), so a database dump cannot be replayed against the webhook.
export async function registerService(input, io) {
  const actor = await io.actor();
  const name = String(input.name || '').trim();
  const slug = String(input.slug || '').trim().toLowerCase();
  const team = String(input.team || '').trim();
  const tier = Number(input.tier);
  if (!name || name.length > 80) return { error: 'Invalid' };
  if (!/^[a-z0-9][a-z0-9-]{1,39}$/.test(slug)) return { error: 'Invalid' };
  if (!Number.isInteger(tier) || tier < 1 || tier > 3) return { error: 'Invalid' };
  const email = String((actor && actor.email) || '').trim();
  if (!email || email.indexOf('@') < 1) return { error: 'Invalid' };

  const token = (await io.new()).replace(/-/g, '') + (await io.new()).replace(/-/g, '');
  const tokenHash = await io.hash(token);
  const answer = await io.remote('LedgerApi', 'registerService', {
    name,
    slug,
    tier,
    team,
    oncallEmail: email,
    tokenHash,
  });
  if (answer.status === 201 && answer.body) return { result: { service: answer.body, token } };
  if (answer.status === 409) return { error: 'Conflict' };
  if (answer.status === 400) return { error: 'Invalid' };
  throw new Error('ledger answered ' + answer.status);
}

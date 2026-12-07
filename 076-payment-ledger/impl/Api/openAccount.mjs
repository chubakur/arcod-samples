// The signed-in user owns the account: the body never trusts an owner id or
// an email field. actor().email is what Keycloak asserted, so the welcome
// letter needs no address in the request (#94).
export async function openAccount(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const currency = String(input.currency || '').trim().toUpperCase();
  if (!/^[A-Z]{3}$/.test(currency)) return { error: 'Invalid' };
  const label = String(input.label || '').trim();
  if (!label) return { error: 'Invalid' };

  const now = new Date().toISOString();
  const id = await io.new();
  const ownerEmail = String(actor.email || '');
  await io.insert('Account', {
    id,
    ownerId: actor.id,
    ownerEmail,
    label,
    currency,
    balanceMinor: 0,
    phase: 'open',
    createdAt: now,
    updatedAt: now,
  });

  if (ownerEmail) {
    await io.mailSend({
      from: 'ledger@payments.test',
      to: ownerEmail,
      subject: 'Payment account opened',
      text: 'Account ' + id + ' (' + currency + ') is ready for ' + label + '.' + String.fromCharCode(10),
    });
  }

  return { result: { id, label, currency, ownerEmail, balanceMinor: 0 } };
}

// One profile per identity: the userId is the unique key, so a second POST is
// 409 instead of a second payout account. The plan is the only price knob the
// edge keeps; the commission itself is frozen onto the order.
export async function createSeller(input, io) {
  const actor = await io.actor();
  const displayName = String(input.displayName || '').trim();
  const email = String(input.email || '').trim();
  const country = String(input.country || '').trim().toUpperCase();
  const plan = String(input.plan || 'standard').trim();
  const payoutAccount = String(input.payoutAccount || '').trim();

  if (!displayName || displayName.length > 80) return { error: 'Invalid' };
  if (!email || email.length > 160 || !email.includes('@')) return { error: 'Invalid' };
  if (!/^[A-Z]{2}$/.test(country)) return { error: 'Invalid' };
  if (plan !== 'standard' && plan !== 'pro') return { error: 'Invalid' };
  if (!payoutAccount || payoutAccount.length > 64) return { error: 'Invalid' };

  const existing = await io.find('Seller', { where: { userId: actor.id }, limit: 1 });
  if ((existing.items || []).length > 0) return { error: 'Conflict' };

  const seller = {
    id: await io.new(),
    userId: actor.id,
    displayName,
    email,
    country,
    plan,
    payoutAccount,
    status: 'active',
    createdAt: new Date().toISOString(),
  };
  await io.insert('Seller', seller);
  return { result: seller };
}

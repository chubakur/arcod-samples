// An admin credits an advertiser account. The balance is cents; nothing here
// touches reserved funds.
export async function addFunds(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const roles = Array.isArray(actor.roles) ? actor.roles : [];
  if (!roles.includes('admin')) return { error: 'Forbidden' };
  const advertiserId = String(input.advertiserId || '').trim();
  const amount = Number(input.amountCents);
  if (!advertiserId) return { error: 'Invalid' };
  if (!Number.isInteger(amount) || amount <= 0 || amount > 100000000) return { error: 'Invalid' };
  const row = await io.fetch('Advertiser', advertiserId);
  if (!row) return { error: 'NotFound' };
  const now = new Date().toISOString();
  await io.updateWhere('Advertiser', { id: advertiserId }, {
    balanceCents: { inc: amount },
    updatedAt: now,
  });
  const updated = await io.fetch('Advertiser', advertiserId);
  return { result: updated };
}

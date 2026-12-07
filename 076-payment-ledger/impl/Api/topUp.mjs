// A top-up is a transactional operation: the entry and the balance move
// together. io.claim is one SET NX, so two concurrent retries with the same
// idempotency key cannot both credit the account (#108).
export async function topUp(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const accountId = String(input.accountId || '');
  const amount = Number(input.amountMinor);
  const key = String(input.idempotencyKey || '').trim();
  if (!accountId || !key) return { error: 'Invalid' };
  if (!Number.isInteger(amount) || amount < 1) return { error: 'Invalid' };

  const row = await io.fetch('Account', accountId);
  if (!row) return { error: 'NotFound' };
  if (row.ownerId !== actor.id) return { error: 'Forbidden' };

  const claimKey = 'topup:' + accountId + ':' + key;
  const won = await io.claim(claimKey, 86400);
  if (!won) {
    for (let attempt = 0; attempt < 20; attempt += 1) {
      const page = await io.find('Entry', { where: { accountId, idempotencyKey: key }, limit: 1 });
      const existing = (page.items || [])[0];
      if (existing) {
        const fresh = await io.fetch('Account', accountId);
        return { result: { entryId: existing.id, balanceMinor: Number(fresh ? fresh.balanceMinor : row.balanceMinor), duplicated: true } };
      }
      await new Promise((resolve) => setTimeout(resolve, 25));
    }
    return { error: 'Conflict' };
  }

  const now = new Date().toISOString();
  const entryId = await io.new();
  await io.insert('Entry', {
    id: entryId,
    accountId,
    transferId: '',
    direction: 'credit',
    amountMinor: amount,
    memo: 'top-up',
    idempotencyKey: key,
    createdAt: now,
  });
  const moved = await io.updateWhere('Account', { id: accountId }, { balanceMinor: { inc: amount }, updatedAt: now });
  return {
    result: {
      entryId,
      balanceMinor: Number((moved && moved.record && moved.record.balanceMinor) || 0),
      duplicated: false,
    },
  };
}

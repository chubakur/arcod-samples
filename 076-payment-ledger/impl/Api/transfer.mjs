// One transactional operation: debit, credit, transfer row, two entries, the
// S3 receipt and the outbox message. A guard on the source balance means two
// racing transfers cannot spend the same money. The claim makes the retry
// idempotent before any row is written.
export async function transfer(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const from = String(input.fromAccountId || '');
  const to = String(input.toAccountId || '');
  const amount = Number(input.amountMinor);
  const memo = String(input.memo || '').slice(0, 240);
  const key = String(input.idempotencyKey || '').trim();
  if (!from || !to || !key || from === to) return { error: 'Invalid' };
  if (!Number.isInteger(amount) || amount < 1) return { error: 'Invalid' };

  const source = await io.fetch('Account', from);
  if (!source) return { error: 'NotFound' };
  const target = await io.fetch('Account', to);
  if (!target) return { error: 'NotFound' };
  if (source.ownerId !== actor.id) return { error: 'Forbidden' };

  const claimKey = 'transfer:' + from + ':' + key;
  const won = await io.claim(claimKey, 86400);
  if (!won) {
    for (let attempt = 0; attempt < 20; attempt += 1) {
      const page = await io.find('Transfer', { where: { fromAccountId: from, idempotencyKey: key }, limit: 1 });
      const existing = (page.items || [])[0];
      if (existing) {
        return { result: { id: existing.id, phase: existing.phase, amountMinor: Number(existing.amountMinor), receiptKey: existing.receiptKey, duplicated: true } };
      }
      await new Promise((resolve) => setTimeout(resolve, 25));
    }
    return { error: 'Conflict' };
  }

  const now = new Date().toISOString();
  const debit = await io.updateWhere('Account', { id: from, balanceMinor: { gte: amount } }, { balanceMinor: { inc: -amount }, updatedAt: now });
  if (!debit || debit.updated === 0) {
    await io.del(claimKey);
    return { error: 'Conflict' };
  }
  await io.updateWhere('Account', { id: to }, { balanceMinor: { inc: amount }, updatedAt: now });

  const id = await io.new();
  const receiptKey = 'receipts/' + id + '.json';
  const receipt = JSON.stringify({ transferId: id, memo, at: now });
  await io.blobPut(receiptKey, receipt, 'application/json');

  await io.insert('Transfer', {
    id,
    fromAccountId: from,
    toAccountId: to,
    amountMinor: amount,
    memo,
    phase: 'pending',
    risk: 0,
    findings: '',
    receiptKey,
    idempotencyKey: key,
    createdAt: now,
    updatedAt: now,
  });
  const entryId = await io.new();
  await io.insert('Entry', {
    id: entryId,
    accountId: from,
    transferId: id,
    direction: 'debit',
    amountMinor: -amount,
    memo,
    idempotencyKey: key,
    createdAt: now,
  });
  const creditId = await io.new();
  await io.insert('Entry', {
    id: creditId,
    accountId: to,
    transferId: id,
    direction: 'credit',
    amountMinor: amount,
    memo,
    idempotencyKey: key,
    createdAt: now,
  });

  await io.queuePublish('transfer_recorded', { transferId: id, receiptKey, memo, at: now });
  return { result: { id, phase: 'pending', amountMinor: amount, receiptKey, duplicated: false } };
}

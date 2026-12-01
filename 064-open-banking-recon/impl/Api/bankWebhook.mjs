// The bank posts one transaction. The raw body is archived in S3 before the
// screener sees it, and externalId makes a bank retry a no-op: the same row is
// answered again instead of creating a second transaction.
const EXT = /^[A-Za-z0-9._:-]{3,80}$/;
const TX_CCY = /^[A-Z]{3}$/;

export async function bankWebhook(input, io) {
  const accountId = String(input.accountId || '');
  const externalId = String(input.externalId || '').trim();
  const bankRef = String(input.bankRef || '').trim();
  const amountCents = Number(input.amountCents);
  const currency = String(input.currency || '').trim().toUpperCase();
  const counterparty = String(input.counterparty || '').trim();
  const valueDate = String(input.valueDate || '').trim();

  if (!EXT.test(externalId)) return { error: 'Invalid' };
  if (!bankRef || bankRef.length > 80) return { error: 'Invalid' };
  if (!Number.isInteger(amountCents) || amountCents < 1 || amountCents > 100000000) return { error: 'Invalid' };
  if (!TX_CCY.test(currency)) return { error: 'Invalid' };
  if (!counterparty || counterparty.length > 160) return { error: 'Invalid' };
  if (!valueDate) return { error: 'Invalid' };

  const account = await io.fetch('Account', accountId);
  if (!account) return { error: 'NotFound' };

  const existing = await io.find('BankTx', { where: { externalId }, limit: 1 });
  if (existing.items.length > 0) return { result: existing.items[0] };

  const id = await io.new();
  const now = new Date().toISOString();
  const rawKey = 'raw/' + accountId + '/' + externalId + '.json';
  const row = {
    id,
    accountId,
    externalId,
    bankRef,
    amountCents,
    currency,
    counterparty,
    valueDate,
    rawKey,
    phase: 'received',
    normalizedRef: '',
    feeCents: 0,
    riskScore: 0,
    flags: '',
    createdAt: now,
  };
  await io.blobPutBytes(rawKey, Buffer.from(JSON.stringify({ row, receivedAt: now }), 'utf8'), 'application/json');
  await io.insert('BankTx', row);
  await io.queuePublish('raw', {
    txId: id,
    accountId,
    externalId,
    bankRef,
    amountCents,
    currency,
    expectedCurrency: account.currency,
  });
  return { result: row };
}

// An expected payment: reference + amount + currency is what a bank transaction
// is later matched against. The reference is unique across the treasury, so a
// webhook can never match two expected payments by accident.
const REF = /^[A-Z0-9][A-Z0-9-]{2,30}$/;
const PAYMENT_CCY = /^[A-Z]{3}$/;

export async function createPayment(input, io) {
  const actor = await io.actor();
  const accountId = String(input.accountId || '');
  const reference = String(input.reference || '').trim().toUpperCase();
  const amountCents = Number(input.amountCents);
  const currency = String(input.currency || '').trim().toUpperCase();
  const counterparty = String(input.counterparty || '').trim();
  const dueDate = String(input.dueDate || '');

  if (!REF.test(reference)) return { error: 'Invalid' };
  if (!Number.isInteger(amountCents) || amountCents < 1 || amountCents > 100000000) return { error: 'Invalid' };
  if (!PAYMENT_CCY.test(currency)) return { error: 'Invalid' };
  if (!counterparty || counterparty.length > 160) return { error: 'Invalid' };
  if (!dueDate || Number.isNaN(Date.parse(dueDate))) return { error: 'Invalid' };

  const account = await io.fetch('Account', accountId);
  if (!account) return { error: 'NotFound' };
  if (account.ownerId !== actor.id && !actor.admin) return { error: 'Forbidden' };

  const existing = await io.find('Payment', { where: { reference }, limit: 1 });
  if (existing.items.length > 0) return { error: 'Conflict' };

  const payment = {
    id: await io.new(),
    accountId,
    reference,
    amountCents,
    currency,
    counterparty,
    dueDate: new Date(dueDate).toISOString(),
    phase: 'expected',
  };
  await io.insert('Payment', payment);
  return { result: payment };
}

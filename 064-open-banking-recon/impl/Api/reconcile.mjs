// Exact matching: normalized reference + amount + currency. A transaction that
// cannot match is an exception, never a silent skip; leftovers are sent to the
// bank's detail API so the exception carries a human-readable reason.
function cell(value) {
  const text = String(value == null ? '' : value);
  return /[",\n]/.test(text) ? '"' + text.replace(/"/g, '""') + '"' : text;
}

export async function reconcile(input, io) {
  const runId = String(input.runId || '');
  const run = await io.fetch('ReconRun', runId);
  if (!run) return { result: { skipped: true } };
  if (run.phase === 'done') return { result: { matched: run.matched, exceptions: run.exceptions } };

  const account = await io.fetch('Account', run.accountId);
  if (!account) return { result: { skipped: true } };

  await io.update('ReconRun', runId, { phase: 'running' });

  const txs = await io.find('BankTx', { where: { accountId: run.accountId, phase: 'normalized' }, limit: 1000 });
  const payments = await io.find('Payment', { where: { accountId: run.accountId, phase: 'expected' }, limit: 1000 });
  const byRef = new Map();
  for (const payment of payments.items) byRef.set(payment.reference, payment);

  const exceptions = [];
  let matched = 0;
  let amountCents = 0;
  const now = new Date().toISOString();

  for (const tx of txs.items) {
    const flags = String(tx.flags || '');
    const payment = byRef.get(tx.normalizedRef);
    let reason = '';

    if (flags.includes('duplicate_reference')) reason = 'duplicate_reference';
    else if (!payment) reason = 'no_expected_payment';
    else if (payment.currency !== tx.currency) reason = 'currency_mismatch';
    else if (Number(payment.amountCents) !== Number(tx.amountCents)) reason = 'amount_mismatch';

    if (!reason) {
      await io.update('Payment', payment.id, { phase: 'paid' });
      await io.update('BankTx', tx.id, { phase: 'matched' });
      matched += 1;
      amountCents += Number(tx.amountCents);
      byRef.delete(tx.normalizedRef);
      continue;
    }

    let detail = 'reference ' + (tx.normalizedRef || tx.bankRef) + ' has no expected payment';
    if (reason === 'duplicate_reference') detail = 'reference ' + tx.normalizedRef + ' was already seen in the dedup window';
    if (reason === 'currency_mismatch') detail = 'expected ' + payment.currency + ', bank sent ' + tx.currency;
    if (reason === 'amount_mismatch') detail = 'expected ' + payment.amountCents + ', bank sent ' + tx.amountCents;
    if (reason === 'no_expected_payment') {
      try {
        const answer = await io.remote('BankApi', 'detail', { externalId: tx.externalId });
        if (answer && Number(answer.status) === 200 && answer.body) {
          detail = String(answer.body.narrative || detail) + ' (bank risk ' + Number(answer.body.riskScore || 0) + ')';
        } else if (answer) {
          detail = detail + ' (bank detail ' + Number(answer.status) + ')';
        }
      } catch (error) {
        detail = detail + ' (bank detail unavailable: ' + String(error && error.message ? error.message : error) + ')';
      }
    }

    await io.update('BankTx', tx.id, { phase: 'exception' });
    await io.insert('ReconException', {
      id: await io.new(),
      runId,
      txId: tx.id,
      reason,
      detail,
      createdAt: now,
    });
    exceptions.push({ txId: tx.id, externalId: tx.externalId, reason, detail });
  }

  const lines = ['txId,externalId,reason,detail'];
  for (const row of exceptions) {
    lines.push([row.txId, row.externalId, row.reason, row.detail].map(cell).join(','));
  }
  const csv = lines.join('\n') + '\n';
  await io.blobPutBytes('reports/' + runId + '.csv', Buffer.from(csv, 'utf8'), 'text/csv');

  await io.update('ReconRun', runId, {
    matched,
    exceptions: exceptions.length,
    amountCents,
    phase: 'done',
  });

  await io.mailSend({
    from: 'treasury@recon.test',
    to: account.ownerEmail,
    subject: 'Reconciliation ' + run.period + ' for ' + account.name,
    text: 'Account ' + account.iban + ' (' + account.currency + ')\n'
      + 'matched:    ' + matched + '\n'
      + 'exceptions: ' + exceptions.length + '\n'
      + 'amount:     ' + amountCents + ' cents\n',
  });

  return { result: { matched, exceptions: exceptions.length } };
}

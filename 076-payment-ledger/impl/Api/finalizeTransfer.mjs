export async function finalizeTransfer(input, io) {
  const id = String(input.transferId || '');
  if (!id) return { result: { updated: false } };
  const row = await io.fetch('Transfer', id);
  if (!row) return { result: { updated: false } };
  const verdict = String(input.verdict || 'clean');
  const phase = verdict === 'flagged' ? 'flagged' : 'cleared';
  const risk = Number(input.risk || 0);
  const findings = String(input.findings || '');
  const now = new Date().toISOString();
  await io.update('Transfer', id, { phase, risk, findings, updatedAt: now });
  await io.publish('account:' + row.fromAccountId, { type: 'transfer', transferId: id, phase, risk });
  await io.publish('account:' + row.toAccountId, { type: 'transfer', transferId: id, phase, risk });

  if (phase === 'flagged') {
    const account = await io.fetch('Account', row.fromAccountId);
    if (account && account.ownerEmail) {
      await io.mailSend({
        from: 'ledger@payments.test',
        to: String(account.ownerEmail),
        subject: 'Transfer flagged by the guard',
        text: 'Transfer ' + id + ' is on hold.' + String.fromCharCode(10)
          + 'Risk: ' + risk + '/100' + String.fromCharCode(10)
          + 'Findings: ' + findings + String.fromCharCode(10),
      });
    }
  }
  return { result: { updated: true, phase } };
}

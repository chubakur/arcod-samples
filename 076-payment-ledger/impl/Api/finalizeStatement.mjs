export async function finalizeStatement(input, io) {
  const id = String(input.statementId || '');
  if (!id) return { result: { updated: false } };
  const statement = await io.fetch('Statement', id);
  if (!statement) return { result: { updated: false } };
  const now = new Date().toISOString();
  const rows = Number(input.rows || 0);
  const total = Number(input.totalMinor || 0);
  await io.update('Statement', id, {
    blobKey: String(input.blobKey || ''),
    rows,
    totalMinor: total,
    phase: 'ready',
    updatedAt: now,
  });
  const account = await io.fetch('Account', statement.accountId);
  if (account && account.ownerEmail) {
    await io.mailSend({
      from: 'ledger@payments.test',
      to: String(account.ownerEmail),
      subject: 'Statement ready',
      text: 'Statement ' + id + ' for ' + statement.period + ' is ready.' + String.fromCharCode(10)
        + 'Rows: ' + rows + ', total: ' + total + ' minor units.' + String.fromCharCode(10)
        + 'Object: ' + String(input.blobKey || '') + String.fromCharCode(10),
    });
  }
  return { result: { updated: true } };
}

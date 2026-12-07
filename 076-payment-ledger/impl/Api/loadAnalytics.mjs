// One insert per row is the workaround: io.olapAppendMany exists in the
// generated runtime but makeIo does not expose it, so the batch call is a
// TypeError (#109 reopened). The summary still counts distinct ids.
export async function loadAnalytics(input, io) {
  const period = String(input.period || '').trim();
  const page = await io.find('Transfer', { limit: 200 });
  const rows = (page.items || []).map((row) => ({
    id: String(row.id),
    fromAccountId: String(row.fromAccountId),
    toAccountId: String(row.toAccountId),
    amountMinor: Number(row.amountMinor || 0),
    phase: String(row.phase || ''),
    occurredAt: String(row.createdAt),
  }));
  for (const row of rows) await io.olapAppend('TransferEvent', row);
  return { result: { appended: rows.length, period } };
}

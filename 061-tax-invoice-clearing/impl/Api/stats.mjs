// SQL tiles plus the Python audit counters. A dead tax desk must not blank the
// administrator view, so the Python half falls back to zero.
export async function stats(input, io) {
  const batches = await io.count('Batch', {});
  const accepted = await io.count('Batch', { where: { phase: 'accepted' } });
  const rejected = await io.count('Batch', { where: { phase: 'rejected' } });
  const invoices = await io.count('Invoice', {});
  const net = await io.aggregate('Batch', {
    field: 'netCents',
    op: 'sum',
    where: { phase: 'accepted' },
  });
  const vat = await io.aggregate('Batch', {
    field: 'vatCents',
    op: 'sum',
    where: { phase: 'accepted' },
  });

  let audit = { batches: 0, vatCents: 0 };
  try {
    const answer = await io.remote('TaxDeskApi', 'audit', {});
    if (answer && Number(answer.status) < 400) {
      const body = answer.body == null ? answer : answer.body;
      audit = {
        batches: Number(body.batches || 0),
        vatCents: Number(body.vatCents || 0),
      };
    }
  } catch (error) {
    // The SQL half still answers when Python is down.
  }

  return {
    result: {
      batches,
      accepted,
      rejected,
      invoices,
      netCents: Number(net || 0),
      vatCents: Number(vat || 0),
      auditBatches: audit.batches,
      auditVatCents: audit.vatCents,
    },
  };
}

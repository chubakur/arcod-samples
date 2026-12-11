export async function invoice(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const row = await io.fetch('Invoice', String(input.invoiceId || ''));
  if (!row) return { error: 'NotFound' };
  return {
    result: {
      id: row.id, containerId: row.containerId, containerCode: row.containerCode,
      dutyCents: row.dutyCents, handlingCents: row.handlingCents,
      totalCents: row.totalCents, reference: row.reference, createdAt: row.createdAt,
    },
  };
}

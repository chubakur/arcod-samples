// The operator and the trucker read the same view; the manifest key never
// leaves the service.
export async function container(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const row = await io.fetch('Container', String(input.containerId || ''));
  if (!row) return { error: 'NotFound' };
  return {
    result: {
      id: row.id, code: row.code, size: row.size, weightKg: row.weightKg,
      shipper: row.shipper, consigneeEmail: row.consigneeEmail,
      declaredValueCents: row.declaredValueCents, state: row.state,
      block: row.block, crane: row.crane, customs: row.customs,
      invoiceId: row.invoiceId, createdAt: row.createdAt,
    },
  };
}

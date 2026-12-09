export async function invoice(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const invoiceId = String(input.invoiceId || '');
  const row = await io.fetch('Invoice', invoiceId);
  if (!row) return { error: 'NotFound' };
  const roles = Array.isArray(actor.roles) ? actor.roles : [];
  if (String(row.operatorId) !== String(actor.id) && !actor.admin && !roles.includes('operator')) {
    return { error: 'Forbidden' };
  }
  return { result: row };
}

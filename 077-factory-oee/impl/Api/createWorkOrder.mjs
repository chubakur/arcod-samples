// Material is reserved in the ERP before the work order exists. A remote
// refusal is a declared Unavailable, caught in the body so W048 stays quiet.
export async function createWorkOrder(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const code = String(input.code || '').trim().toUpperCase();
  const sku = String(input.sku || '').trim().toUpperCase();
  const targetQty = Number(input.targetQty);
  const dueAt = String(input.dueAt || '');
  if (!/^[A-Z0-9-]{2,24}$/.test(code) || !sku) return { error: 'Invalid' };
  if (!Number.isInteger(targetQty) || targetQty < 1 || targetQty > 1000000) return { error: 'Invalid' };
  if (!dueAt) return { error: 'Invalid' };

  const existing = await io.find('WorkOrder', { where: { code }, limit: 1 });
  if ((existing.items || []).length > 0) return { error: 'Conflict' };

  const id = await io.new();
  let reservation = '';
  try {
    const answer = await io.remote('Erp', 'issueMaterial', { workOrderId: id, sku, qty: targetQty });
    let body = answer && answer.body;
    if (typeof body === 'string') body = JSON.parse(body);
    if (answer && Number(answer.status) >= 400) throw new Error('erp refused');
    reservation = String((body && body.reservation) || '');
  } catch (error) {
    return { error: 'Unavailable' };
  }
  if (!reservation) return { error: 'Unavailable' };

  const now = new Date().toISOString();
  await io.insert('WorkOrder', {
    id,
    code,
    sku,
    targetQty,
    producedQty: 0,
    scrapQty: 0,
    materialReservation: reservation,
    phase: 'planned',
    dueAt,
    createdAt: now,
    updatedAt: now,
  });
  return { result: { id, code, materialReservation: reservation, phase: 'planned' } };
}

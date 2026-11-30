// Disputes open on a settled order only, one per order. The order row moves to
// disputed in the same request, so the statement never claims a state the
// dispute contradicts.
export async function openDispute(input, io) {
  const actor = await io.actor();
  const orderId = String(input.orderId || '');
  const reason = String(input.reason || '').trim();
  if (!orderId) return { error: 'NotFound' };
  if (!reason || reason.length > 500) return { error: 'Invalid' };

  const order = await io.fetch('Order', orderId);
  if (!order) return { error: 'NotFound' };
  if (order.buyerId !== actor.id) return { error: 'Forbidden' };
  if (order.status !== 'settled') return { error: 'Conflict' };

  const existing = await io.find('Dispute', { where: { orderId }, limit: 1 });
  if ((existing.items || []).length > 0) return { error: 'Conflict' };

  const now = new Date().toISOString();
  const dispute = {
    id: await io.new(),
    orderId,
    buyerId: actor.id,
    reason,
    status: 'open',
    resolution: '',
    createdAt: now,
    resolvedAt: null,
  };
  await io.insert('Dispute', dispute);
  await io.update('Order', orderId, { status: 'disputed', disputedAt: now });
  return { result: dispute };
}

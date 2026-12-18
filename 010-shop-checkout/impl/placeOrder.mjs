export async function placeOrder(input, io) {
  const productId = String(input.product || '');
  const qty = Number(input.qty);
  const token = String(input.token || '');

  if (!productId) return { error: 'Invalid' };
  if (!Number.isInteger(qty) || qty < 1 || qty > 99) return { error: 'Invalid' };
  if (!token || token.length > 64) return { error: 'Invalid' };

  const product = await io.fetch('Product', productId);
  if (!product) return { error: 'NotFound' };

  // Reserve the units with one conditional write: the stock predicate and the
  // decrement travel together, so two concurrent orders cannot oversell.
  const reserved = await io.updateWhere('Product', {
    id: productId,
    stock: { gte: qty },
  }, { stock: { dec: qty } });
  if (!reserved || Number(reserved.updated) === 0) return { error: 'Conflict' };

  const id = await io.new();
  const amount = Number(product.price) * qty;
  const now = new Date().toISOString();

  let auth = null;
  try {
    const out = await io.remote('Gateway', 'authorize', { order: id, amount, token });
    if (out && out.status >= 200 && out.status < 300) auth = out.body;
  } catch {
    // The gateway said nothing: the reservation is returned to the shelf.
    await io.updateWhere('Product', { id: productId }, { stock: { inc: qty } });
    return { error: 'Unavailable' };
  }
  if (!auth || typeof auth.ref !== 'string' || auth.ref.length === 0) {
    await io.updateWhere('Product', { id: productId }, { stock: { inc: qty } });
    return { error: 'Unavailable' };
  }

  const approved = Boolean(auth.approved);
  const order = {
    id,
    product: productId,
    sku: product.sku,
    qty,
    amount,
    status: approved ? 'paid' : 'rejected',
    paymentRef: auth.ref,
    createdAt: now,
    packedAt: null,
  };
  await io.insert('Order', order);

  if (!approved) {
    await io.updateWhere('Product', { id: productId }, { stock: { inc: qty } });
    return { result: order };
  }

  await io.queuePublish('pack', id);
  return { result: order };
}

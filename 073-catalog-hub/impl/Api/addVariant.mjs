// One more SKU on a draft or published product. The count moves in the same
// transaction as the row.
export async function addVariant(input, io) {
  const actor = await io.actor();
  const productId = String(input.productId || '');
  const sku = String(input.sku || '').trim().toUpperCase();
  const title = String(input.title || '').trim();
  const priceCents = Number(input.priceCents);
  const costCents = Number(input.costCents);
  const stock = Number(input.stock);
  if (!/^[A-Z0-9-]{2,40}$/.test(sku) || !title) return { error: 'Invalid' };
  if (!Number.isInteger(priceCents) || priceCents < 0) return { error: 'Invalid' };
  if (!Number.isInteger(costCents) || costCents < 0) return { error: 'Invalid' };
  if (!Number.isInteger(stock) || stock < 0) return { error: 'Invalid' };

  const product = await io.fetch('Product', productId);
  if (!product) return { error: 'NotFound' };
  if (product.vendorId !== actor.id && !actor.admin) return { error: 'Forbidden' };
  const clash = await io.find('Variant', { where: { sku }, limit: 1 });
  if ((clash.items || []).length) return { error: 'SkuTaken' };

  const now = new Date().toISOString();
  const row = {
    id: await io.new(),
    productId,
    sku,
    title,
    priceCents,
    costCents,
    stock,
    currency: product.currency,
    createdAt: now,
  };
  await io.insert('Variant', row);
  await io.update('Product', productId, {
    variantCount: Number(product.variantCount || 0) + 1,
    updatedAt: now,
  });
  return { result: row };
}

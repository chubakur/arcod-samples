// The snapshot is the unit Python audits. Publishing is a state change and a
// queue hand-off; the storefront keeps reading SQL rows.
export async function publish(input, io) {
  const actor = await io.actor();
  const productId = String(input.productId || '');
  const product = await io.fetch('Product', productId);
  if (!product) return { error: 'NotFound' };
  if (product.vendorId !== actor.id && !actor.admin) return { error: 'Forbidden' };
  if (product.phase === 'published') return { error: 'Conflict' };

  const page = await io.find('Variant', { where: { productId }, order: 'sku asc', limit: 500 });
  const variants = (page.items || []).map((v) => ({
    sku: v.sku,
    title: v.title,
    priceCents: Number(v.priceCents),
    costCents: Number(v.costCents),
    stock: Number(v.stock),
  }));
  if (!variants.length) return { error: 'Invalid' };

  const now = new Date().toISOString();
  const key = 'catalog/' + productId + '.json';
  const snapshot = {
    productId,
    slug: product.slug,
    title: product.title,
    currency: product.currency,
    vendorEmail: product.vendorEmail,
    publishedAt: now,
    variants,
  };
  await io.blobPut(key, JSON.stringify(snapshot), 'application/json');
  await io.update('Product', productId, {
    phase: 'published',
    publishedAt: now,
    updatedAt: now,
  });
  await io.del('catalog:storefront:' + product.slug);
  await io.queuePublish('product_published', {
    productId,
    key,
    vendorEmail: product.vendorEmail,
    slug: product.slug,
    at: now,
  });
  return { result: { productId, phase: 'published', auditQueued: true } };
}

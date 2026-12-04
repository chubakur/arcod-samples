// A view is a counter in Redis, not a write to the product row.
export async function productView(input, io) {
  const productId = String(input.productId || '');
  const product = await io.fetch('Product', productId);
  if (!product || product.phase !== 'published') return { error: 'NotFound' };
  const views = await io.counter('catalog:views:' + productId, 1);
  return { result: { productId, views } };
}

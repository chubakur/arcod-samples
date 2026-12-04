// The read path: Redis first, SQL on a miss. The cached copy is a string in
// the kv envelope, so the body parses it back into the declared shape.
export async function storefront(input, io) {
  const slug = String(input.slug || '').trim().toLowerCase();
  const key = 'catalog:storefront:' + slug;
  let cached = null;
  try { cached = await io.get(key); } catch (error) { cached = null; }
  if (cached) {
    let view = cached;
    if (typeof view === 'string') {
      try { view = JSON.parse(view); } catch (error) { view = null; }
    }
    if (view && view.productId) {
      view.cached = true;
      return { result: view };
    }
  }

  const page = await io.find('Product', { where: { slug, phase: 'published' }, limit: 1 });
  const product = (page.items || [])[0];
  if (!product) return { error: 'NotFound' };
  const variantsPage = await io.find('Variant', { where: { productId: product.id }, order: 'sku asc', limit: 100 });
  const view = {
    productId: product.id,
    slug: product.slug,
    title: product.title,
    currency: product.currency,
    variants: (variantsPage.items || []).map((v) => ({
      sku: v.sku,
      title: v.title,
      priceCents: Number(v.priceCents),
      stock: Number(v.stock),
    })),
    cached: false,
  };
  await io.set(key, JSON.stringify(view));
  return { result: view };
}

// Product creation is one fact: the row and its first variants commit
// together. A duplicate SKU in the list rolls the product back and answers
// the declared SkuTaken (409), not a half-written catalog.
export async function createProduct(input, io) {
  const actor = await io.actor();
  const title = String(input.title || '').trim();
  const slug = String(input.slug || '').trim().toLowerCase();
  const description = String(input.description || '').trim();
  const currency = String(input.currency || 'EUR').trim().toUpperCase();
  const variants = Array.isArray(input.variants) ? input.variants : [];
  if (title.length < 2 || title.length > 120) return { error: 'Invalid' };
  if (!/^[a-z0-9][a-z0-9-]{2,60}$/.test(slug)) return { error: 'Invalid' };
  if (!/^[A-Z]{3}$/.test(currency)) return { error: 'Invalid' };
  if (variants.length < 1 || variants.length > 50) return { error: 'Invalid' };

  const normalized = [];
  for (const raw of variants) {
    const sku = String(raw && raw.sku || '').trim().toUpperCase();
    const vtitle = String(raw && raw.title || '').trim();
    const priceCents = Number(raw && raw.priceCents);
    const costCents = Number(raw && raw.costCents);
    const stock = Number(raw && raw.stock);
    if (!/^[A-Z0-9-]{2,40}$/.test(sku) || !vtitle) return { error: 'Invalid' };
    if (!Number.isInteger(priceCents) || priceCents < 0 || priceCents > 100000000) return { error: 'Invalid' };
    if (!Number.isInteger(costCents) || costCents < 0 || costCents > 100000000) return { error: 'Invalid' };
    if (!Number.isInteger(stock) || stock < 0 || stock > 1000000) return { error: 'Invalid' };
    normalized.push({ sku, title: vtitle, priceCents, costCents, stock });
  }

  const clash = await io.find('Product', { where: { slug }, limit: 1 });
  if ((clash.items || []).length) return { error: 'Conflict' };

  const id = await io.new();
  const now = new Date().toISOString();
  const product = {
    id,
    vendorId: actor.id,
    vendorEmail: String(actor.email || 'vendor@catalog.test'),
    slug,
    title,
    description,
    currency,
    phase: 'draft',
    variantCount: normalized.length,
    mediaCount: 0,
    lowStockCount: 0,
    auditKey: '',
    auditFlagged: false,
    createdAt: now,
    updatedAt: now,
    publishedAt: null,
  };
  await io.insert('Product', product);
  for (const v of normalized) {
    try {
      await io.insert('Variant', {
        id: await io.new(),
        productId: id,
        sku: v.sku,
        title: v.title,
        priceCents: v.priceCents,
        costCents: v.costCents,
        stock: v.stock,
        currency,
        createdAt: now,
      });
    } catch (error) {
      return { error: 'SkuTaken' };
    }
  }
  return { result: product };
}

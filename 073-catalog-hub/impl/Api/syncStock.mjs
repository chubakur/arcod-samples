// The ERP is the source of live stock and cost. A SKU the supplier does not
// know is skipped; if no variant moved, the operation is Unavailable.
export async function syncStock(input, io) {
  const actor = await io.actor();
  const productId = String(input.productId || '');
  const product = await io.fetch('Product', productId);
  if (!product) return { error: 'NotFound' };
  if (product.vendorId !== actor.id && !actor.admin) return { error: 'Forbidden' };

  const page = await io.find('Variant', { where: { productId }, order: 'sku asc', limit: 500 });
  const variants = page.items || [];
  let updated = 0;
  let lowStock = 0;
  for (const variant of variants) {
    let answer;
    try {
      answer = await io.remote('ErpApi', 'stock', { sku: variant.sku });
    } catch (error) {
      continue;
    }
    if (!answer || Number(answer.status) >= 400) continue;
    let body = answer.body == null ? answer : answer.body;
    if (typeof body === 'string') {
      try { body = JSON.parse(body); } catch (error) { continue; }
    }
    const stock = Number(body && body.stock);
    const costCents = Number(body && body.costCents);
    if (!Number.isInteger(stock) || stock < 0) continue;
    if (!Number.isInteger(costCents) || costCents < 0) continue;
    await io.update('Variant', variant.id, { stock, costCents });
    updated += 1;
    if (stock < 5) lowStock += 1;
  }
  if (!updated) return { error: 'Unavailable' };

  const now = new Date().toISOString();
  await io.update('Product', productId, { lowStockCount: lowStock, updatedAt: now });
  await io.del('catalog:storefront:' + product.slug);
  if (lowStock > 0) {
    await io.mailSend({
      from: 'catalog@catalog.test',
      to: String(product.vendorEmail || 'vendor@catalog.test'),
      subject: 'Low stock: ' + product.title,
      text: 'The supplier reports ' + lowStock + ' variant(s) below 5 units for "' + product.title + '".' + String.fromCharCode(10)
        + 'Product: /v1/storefront/' + product.slug + String.fromCharCode(10),
    });
  }
  return { result: { productId, updated, lowStock, erpSeenAt: now } };
}

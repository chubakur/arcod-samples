// A listing is a price, a currency and a shelf count. The seller profile is
// looked up by the token subject, never passed in the body.
export async function createOffer(input, io) {
  const actor = await io.actor();
  const title = String(input.title || '').trim();
  const priceCents = Number(input.priceCents);
  const stock = Number(input.stock);
  const currency = String(input.currency || 'EUR').trim().toUpperCase();

  if (!title || title.length > 120) return { error: 'Invalid' };
  if (!Number.isInteger(priceCents) || priceCents < 100 || priceCents > 10000000) return { error: 'Invalid' };
  if (!Number.isInteger(stock) || stock < 1 || stock > 1000) return { error: 'Invalid' };
  if (!/^[A-Z]{3}$/.test(currency)) return { error: 'Invalid' };

  const page = await io.find('Seller', { where: { userId: actor.id }, limit: 1 });
  const seller = (page.items || [])[0];
  if (!seller || seller.status !== 'active') return { error: 'Forbidden' };

  const offer = {
    id: await io.new(),
    sellerId: seller.id,
    title,
    priceCents,
    currency,
    stock,
    sold: 0,
    status: 'active',
    createdAt: new Date().toISOString(),
  };
  await io.insert('Offer', offer);
  return { result: offer };
}

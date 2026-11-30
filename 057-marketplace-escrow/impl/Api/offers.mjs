// The public shelf. Only active offers with a unit left, newest first; the
// sellerId filter is the storefront of one seller.
export async function offers(input, io) {
  const sellerId = String(input.sellerId || '').trim();
  const where = sellerId
    ? { sellerId, status: 'active', stock: { gt: 0 } }
    : { status: 'active', stock: { gt: 0 } };
  const page = await io.find('Offer', { where, order: 'createdAt desc', limit: 200 });
  return { result: page.items || [] };
}

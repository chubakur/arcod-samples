export async function board(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const roles = Array.isArray(actor.roles) ? actor.roles : [];
  if (!roles.includes('regulator') && !roles.includes('auditor')) return { error: 'Forbidden' };
  const auctions = await io.count('Auction', { where: {} });
  const lots = await io.count('Lot', { where: {} });
  const bids = await io.count('Bid', { where: {} });
  const licenses = await io.count('License', { where: {} });
  const totalCents = await io.aggregate('License', {
    field: 'priceCents',
    op: 'sum',
    where: {},
  });
  const metrics = await io.olapSelect('AuctionMetric', {
    where: {},
    metrics: [{ name: 'n', op: 'count', field: 'id' }],
  });
  return {
    result: {
      auctions: Number(auctions || 0),
      lots: Number(lots || 0),
      bids: Number(bids || 0),
      licenses: Number(licenses || 0),
      totalCents: Number(totalCents || 0),
      metrics: Number(((metrics || [])[0] || {}).n || 0),
    },
  };
}

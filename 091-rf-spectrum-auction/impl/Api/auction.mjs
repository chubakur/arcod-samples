function auctionRows(found) {
  return Array.isArray(found) ? found : ((found && found.items) || []);
}

export async function auction(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const roles = Array.isArray(actor.roles) ? actor.roles : [];
  if (!roles.includes('regulator') && !roles.includes('bidder') && !roles.includes('auditor')) {
    return { error: 'Forbidden' };
  }
  const auctionId = String(input.auctionId || '');
  const row = await io.fetch('Auction', auctionId);
  if (!row) return { error: 'NotFound' };
  const lotCount = await io.count('Lot', { where: { auctionId } });
  const bidCount = await io.count('Bid', { where: { auctionId } });
  return {
    result: {
      id: String(row.id),
      title: String(row.title),
      region: String(row.region),
      state: String(row.state),
      closesAt: String(row.closesAt),
      createdAt: String(row.createdAt),
      lotCount: Number(lotCount || 0),
      bidCount: Number(bidCount || 0),
    },
  };
}

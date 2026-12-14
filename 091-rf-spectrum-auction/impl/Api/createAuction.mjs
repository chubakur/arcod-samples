function createAuctionView(a, lotCount, bidCount) {
  return {
    id: String(a.id),
    title: String(a.title),
    region: String(a.region),
    state: String(a.state),
    closesAt: String(a.closesAt),
    createdAt: String(a.createdAt),
    lotCount: Number(lotCount || 0),
    bidCount: Number(bidCount || 0),
  };
}

export async function createAuction(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const roles = Array.isArray(actor.roles) ? actor.roles : [];
  if (!roles.includes('regulator')) return { error: 'Forbidden' };

  const title = String(input.title || '').trim();
  const region = String(input.region || '').trim().toLowerCase();
  const closesAt = String(input.closesAt || '').trim();
  const when = new Date(closesAt);
  if (title.length < 3 || title.length > 140) return { error: 'Invalid' };
  if (!/^[a-z0-9-]{2,32}$/.test(region)) return { error: 'Invalid' };
  if (!closesAt || Number.isNaN(when.getTime())) return { error: 'Invalid' };

  const auction = {
    id: await io.new(),
    title,
    region,
    state: 'open',
    closesAt: when.toISOString(),
    createdAt: new Date().toISOString(),
  };
  await io.insert('Auction', auction);
  return { result: createAuctionView(auction, 0, 0) };
}

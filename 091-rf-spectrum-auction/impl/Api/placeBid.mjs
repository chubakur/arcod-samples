function placeBidView(bid) {
  return {
    id: String(bid.id),
    auctionId: String(bid.auctionId),
    lotId: String(bid.lotId),
    bidder: String(bid.bidder),
    bidderEmail: String(bid.bidderEmail),
    centerMhz: Number(bid.centerMhz || 0),
    bandwidthMhz: Number(bid.bandwidthMhz || 0),
    amountCents: Number(bid.amountCents || 0),
    state: String(bid.state),
    createdAt: String(bid.createdAt),
  };
}

export async function placeBid(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const roles = Array.isArray(actor.roles) ? actor.roles : [];
  if (!roles.includes('bidder')) return { error: 'Forbidden' };

  const email = String(actor.email || '').trim().toLowerCase();
  if (!email || !email.includes('@')) return { error: 'Invalid' };
  const lotId = String(input.lotId || '');
  const centerMhz = Number(input.centerMhz);
  const bandwidthMhz = Number(input.bandwidthMhz);
  const amountCents = Number(input.amountCents);
  if (!lotId) return { error: 'Invalid' };
  if (!Number.isInteger(centerMhz) || !Number.isInteger(bandwidthMhz) || bandwidthMhz < 1) {
    return { error: 'Invalid' };
  }
  if (!Number.isInteger(amountCents) || amountCents < 0) return { error: 'Invalid' };

  const lot = await io.fetch('Lot', lotId);
  if (!lot) return { error: 'NotFound' };
  if (String(lot.state) !== 'open') return { error: 'Conflict' };
  const auction = await io.fetch('Auction', String(lot.auctionId));
  if (!auction) return { error: 'NotFound' };
  if (String(auction.state) !== 'open') return { error: 'Conflict' };

  const low = centerMhz - Math.floor(bandwidthMhz / 2);
  const high = low + bandwidthMhz;
  if (low < Number(lot.lowMhz) || high > Number(lot.highMhz)) return { error: 'Invalid' };
  if (amountCents < Number(lot.reserveCents)) return { error: 'Invalid' };

  const found = await io.find('Bid', { where: { lotId, bidder: email }, limit: 1 });
  const rows = Array.isArray(found) ? found : ((found && found.items) || []);
  if (rows.length > 0) return { error: 'Conflict' };

  const bid = {
    id: await io.new(),
    auctionId: String(lot.auctionId),
    lotId,
    bidder: email,
    bidderEmail: email,
    centerMhz,
    bandwidthMhz,
    amountCents,
    state: 'submitted',
    createdAt: new Date().toISOString(),
  };
  await io.insert('Bid', bid);
  return { result: placeBidView(bid) };
}

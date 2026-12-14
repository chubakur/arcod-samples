function closeRows(found) {
  return Array.isArray(found) ? found : ((found && found.items) || []);
}

function closeView(a, lotCount, bidCount) {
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

export async function closeAuction(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const roles = Array.isArray(actor.roles) ? actor.roles : [];
  if (!roles.includes('regulator')) return { error: 'Forbidden' };

  const auctionId = String(input.auctionId || '');
  const auction = await io.fetch('Auction', auctionId);
  if (!auction) return { error: 'NotFound' };
  if (String(auction.state) !== 'open') return { error: 'Conflict' };

  const lots = closeRows(await io.find('Lot', { where: { auctionId }, limit: 200 }));
  const bids = closeRows(await io.find('Bid', { where: { auctionId }, limit: 1000 }));
  if (lots.length === 0) return { error: 'Invalid' };

  const reply = await io.remote('RadioRegistry', 'stations', { region: String(auction.region) });
  const status = Number((reply || {}).status || 0);
  const body = (reply && reply.body) || {};
  if (status < 200 || status >= 300 || !Array.isArray(body.stations)) {
    return { error: 'Unavailable' };
  }

  const snapshot = {
    auctionId,
    region: String(auction.region),
    capturedAt: new Date().toISOString(),
    lots: lots.map((lot) => ({
      id: String(lot.id),
      blockCode: String(lot.blockCode),
      lowMhz: Number(lot.lowMhz),
      highMhz: Number(lot.highMhz),
      reserveCents: Number(lot.reserveCents),
    })),
    bids: bids.map((bid) => ({
      id: String(bid.id),
      lotId: String(bid.lotId),
      bidder: String(bid.bidder),
      bidderEmail: String(bid.bidderEmail),
      centerMhz: Number(bid.centerMhz),
      bandwidthMhz: Number(bid.bandwidthMhz),
      amountCents: Number(bid.amountCents),
    })),
    stations: body.stations.map((st) => ({
      callsign: String(st.callsign || ''),
      blockCode: String(st.blockCode || ''),
      lowMhz: Number(st.lowMhz || 0),
      highMhz: Number(st.highMhz || 0),
    })),
  };

  const snapshotKey = 'auctions/' + auctionId + '/snapshot.json';
  const requestedAt = new Date().toISOString();
  try {
    await io.blobPut(snapshotKey, JSON.stringify(snapshot), 'application/json');
  } catch (err) {
    return { error: 'Unavailable' };
  }
  await io.update('Auction', auctionId, { state: 'checking' });
  await io.queuePublish('auction_close_requested', { auctionId, snapshotKey, requestedAt });
  return { result: closeView({ ...auction, state: 'checking' }, lots.length, bids.length) };
}

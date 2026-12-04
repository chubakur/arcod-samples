// The click beacon. The conditional update on clicked is the idempotence
// guard: two beacons for one auction are one click, and the second one still
// answers 200 so the browser does not retry forever.
export async function click(input, io) {
  const auctionId = String(input.auctionId || '').trim();
  if (!auctionId) return { error: 'Invalid' };

  const row = await io.fetch('Auction', auctionId);
  if (!row) return { error: 'NotFound' };

  const moved = await io.updateWhere('Auction', { id: auctionId, clicked: false }, { clicked: true });
  if (moved && Number(moved.updated) > 0) {
    await io.updateWhere('Campaign', { id: row.campaignId }, { clicks: { inc: 1 } });
    await io.olapAppend('Delivery', {
      id: auctionId + ':click',
      auctionId,
      campaignId: String(row.campaignId || ''),
      advertiserId: String(row.advertiserId || ''),
      bidder: 'exchange',
      country: String(row.country || ''),
      userId: String(row.userId || ''),
      kind: 'click',
      priceCents: 0,
      occurredAt: new Date().toISOString(),
    });
  }

  return { result: { auctionId, clicked: true } };
}

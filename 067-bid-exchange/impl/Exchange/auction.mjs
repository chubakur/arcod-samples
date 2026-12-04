// One bid request. Our own campaigns and the three DSPs bid; the highest bid
// wins, and the winner pays max(second bid, floor), never more than its own
// bid. Only a won exchange campaign is billable, so only it lands in SQL and
// ClickHouse; a DSP win is an answer, not a row here.
const DAY = 86400000;

function capKey(campaignId, userId, day) {
  return 'cap:' + campaignId + ':' + userId + ':' + day;
}

function whole(value, fallback) {
  const number = Number(value);
  return Number.isFinite(number) ? Math.floor(number) : fallback;
}

export async function auction(input, io) {
  const placement = String(input.placement || '').trim();
  const country = String(input.country || '').trim().toUpperCase();
  const userId = String(input.userId || '').trim();
  const category = String(input.category || 'general').trim().toLowerCase();
  const floorCents = whole(input.floorCents, -1);

  if (!placement || placement.length > 80) return { error: 'Invalid' };
  if (!/^[A-Z]{2}$/.test(country)) return { error: 'Invalid' };
  if (!userId || userId.length > 120) return { error: 'Invalid' };
  if (floorCents < 0 || floorCents > 10000000) return { error: 'Invalid' };

  const now = new Date();
  const nowIso = now.toISOString();
  const day = nowIso.slice(0, 10);

  // The exchange's own bid: the highest active campaign for this country that
  // still has budget and has not been shown to this user today.
  const page = await io.find('Campaign', { where: { state: 'active' }, order: 'bidCents desc', limit: 200 });
  let own = null;
  for (const campaign of page.items || []) {
    if (String(campaign.country || '').toUpperCase() !== country) continue;
    if (Number(campaign.spentCents || 0) >= Number(campaign.dailyBudgetCents || 0)) continue;
    if (await io.has(capKey(campaign.id, userId, day))) continue;
    own = campaign;
    break;
  }

  const bids = [];
  if (own) {
    bids.push({
      bidder: 'exchange',
      campaignId: own.id,
      campaignName: String(own.name || ''),
      advertiserId: String(own.advertiserId || ''),
      advertiserEmail: String(own.advertiserEmail || ''),
      bidCents: Number(own.bidCents || 0),
      creativeKey: String(own.creativeKey || ''),
      markup: '',
    });
  }

  const request = { placement, country, userId, floorCents, category };
  for (const entry of [
    { alias: 'DspNorth', name: 'north' },
    { alias: 'DspSouth', name: 'south' },
    { alias: 'DspHouse', name: 'house' },
  ]) {
    let answer;
    try {
      answer = await io.remote(entry.alias, 'bid', request);
    } catch (error) {
      continue;
    }
    if (!answer || Number(answer.status) !== 200) continue;
    let body = answer.body;
    if (typeof body === 'string') {
      try { body = JSON.parse(body); } catch (error) { continue; }
    }
    const bidCents = whole(body && body.bidCents, -1);
    if (bidCents < floorCents) continue;
    bids.push({
      bidder: String(body.bidder || entry.name),
      campaignId: '',
      campaignName: '',
      advertiserId: '',
      advertiserEmail: '',
      bidCents,
      creativeKey: '',
      markup: String(body.markup || ''),
    });
  }

  // Highest bid wins; on an exact tie the exchange keeps the impression.
  let winner = null;
  for (const bid of bids) {
    if (!winner || bid.bidCents > winner.bidCents) winner = bid;
  }
  if (!winner) {
    return { result: { auctionId: '', campaignId: '', bidder: 'none', priceCents: 0, creative: '' } };
  }

  let second = floorCents;
  for (const bid of bids) {
    if (bid === winner) continue;
    if (bid.bidCents > second) second = bid.bidCents;
  }
  const priceCents = Math.min(winner.bidCents, Math.max(floorCents, second));

  const auctionId = await io.new();
  const creative = winner.campaignId
    ? String(await io.blobGet(winner.creativeKey) || '')
    : winner.markup;

  if (!winner.campaignId) {
    return { result: { auctionId, campaignId: '', bidder: winner.bidder, priceCents, creative } };
  }

  await io.updateWhere('Campaign', { id: winner.campaignId }, {
    spentCents: { inc: priceCents },
    impressions: { inc: 1 },
  });
  await io.set(capKey(winner.campaignId, userId, day), '1');

  await io.insert('Auction', {
    id: auctionId,
    campaignId: winner.campaignId,
    campaignName: winner.campaignName,
    advertiserId: winner.advertiserId,
    advertiserEmail: winner.advertiserEmail,
    bidder: 'exchange',
    country,
    userId,
    floorCents,
    priceCents,
    clicked: false,
    day,
    createdAt: nowIso,
  });

  await io.olapAppend('Delivery', {
    id: auctionId + ':impression',
    auctionId,
    campaignId: winner.campaignId,
    advertiserId: winner.advertiserId,
    bidder: 'exchange',
    country,
    userId,
    kind: 'impression',
    priceCents,
    occurredAt: nowIso,
  });

  await io.queuePublish('bid_won', {
    campaignId: winner.campaignId,
    advertiserId: winner.advertiserId,
    priceCents,
    dailyBudgetCents: Number(own.dailyBudgetCents || 0),
    at: nowIso,
    day,
  });

  return { result: { auctionId, campaignId: winner.campaignId, bidder: 'exchange', priceCents, creative } };
}

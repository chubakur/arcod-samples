// A tracking beacon arrives publicly. The won-auction record comes from
// Redis, written by the Go bidder; the event is stored pending and sent to the
// Python antifraud consumer.
export async function track(input, io) {
  const auctionId = String(input.auctionId || '').trim();
  const kind = String(input.kind || '').trim().toLowerCase();
  const ip = String(input.ip || '').trim();
  const userAgent = String(input.userAgent || '').trim();
  let occurredAt = String(input.occurredAt || '').trim();
  if (!auctionId || auctionId.length > 120) return { error: 'Invalid' };
  if (kind !== 'impression' && kind !== 'click') return { error: 'Invalid' };
  if (!ip || ip.length > 64) return { error: 'Invalid' };
  if (userAgent.length > 500) return { error: 'Invalid' };
  if (!occurredAt) occurredAt = new Date().toISOString();
  if (!/^\d{4}-\d{2}-\d{2}T/.test(occurredAt) || occurredAt.length > 40) return { error: 'Invalid' };

  const rawBid = await io.get('rtb:bid:' + auctionId);
  if (!rawBid) return { error: 'NotFound' };
  let bid = rawBid;
  if (typeof bid === 'string') {
    try { bid = JSON.parse(bid); } catch (error) { bid = null; }
  }
  if (!bid || !bid.campaignId) return { error: 'NotFound' };

  const campaignId = String(bid.campaignId || '');
  const advertiserId = String(bid.advertiserId || '');
  const userId = String(bid.userId || '');
  const placement = String(bid.placement || '');
  const priceCents = kind === 'impression' ? Number(bid.priceCents || 0) : 0;
  const day = occurredAt.slice(0, 10);
  const now = new Date().toISOString();
  const eventId = await io.new();

  await io.insert('Event', {
    id: eventId,
    auctionId,
    campaignId,
    advertiserId,
    kind,
    userId,
    ip,
    userAgent,
    placement,
    occurredAt,
    day,
    priceCents,
    state: 'pending',
    valid: false,
    reasons: '',
    amountCents: 0,
    chargeState: '',
    createdAt: now,
    updatedAt: now,
  });

  await io.queuePublish('ad_event', {
    eventId,
    auctionId,
    campaignId,
    advertiserId,
    kind,
    userId,
    priceCents,
    ip,
    userAgent,
    occurredAt,
    day,
  });
  return { result: { eventId, accepted: true } };
}

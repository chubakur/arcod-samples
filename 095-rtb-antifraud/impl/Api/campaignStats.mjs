// ClickHouse answers impressions, clicks, spend and reach; SQL answers the
// campaign owner and budget. eCPM is spend per thousand impressions.
export async function campaignStats(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const roles = Array.isArray(actor.roles) ? actor.roles : [];
  if (!roles.includes('advertiser') && !roles.includes('admin')) return { error: 'Forbidden' };
  const campaignId = String(input.campaignId || '').trim();
  const row = await io.fetch('Campaign', campaignId);
  if (!row) return { error: 'NotFound' };
  const admin = roles.includes('admin') || Boolean(actor.admin);
  if (!admin && String(row.advertiserId) !== String(actor.id)) return { error: 'Forbidden' };

  const totals = await io.olapSelect('AdMetric', {
    where: { campaignId },
    metrics: [
      { name: 'events', op: 'count' },
      { name: 'cents', op: 'sum', field: 'priceCents' },
      { name: 'people', op: 'count', field: 'userId', distinct: true },
    ],
    limit: 1,
  });
  const total = (totals || [])[0] || {};
  const byKind = await io.olapSelect('AdMetric', {
    where: { campaignId },
    groupBy: ['kind'],
    metrics: [{ name: 'events', op: 'count' }],
    limit: 10,
  });
  let impressions = 0;
  let clicks = 0;
  for (const entry of byKind || []) {
    if (String(entry.kind) === 'click') clicks += Number(entry.events || 0);
    else impressions += Number(entry.events || 0);
  }
  const spendCents = Number(total.cents || 0);
  const users = Number(total.people || 0);
  const ctr = impressions > 0 ? clicks / impressions : 0;
  const ecpm = impressions > 0 ? (spendCents * 1000) / impressions : 0;
  return { result: { campaignId, impressions, clicks, spendCents, users, ctr, ecpm } };
}

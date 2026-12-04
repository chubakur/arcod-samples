// SQL answers the budget; ClickHouse answers the deliveries. A campaign the
// caller does not own is Forbidden, an unknown one is NotFound.
export async function campaignStats(input, io) {
  const actor = await io.actor();
  const campaignId = String(input.campaignId || '').trim();
  const campaign = await io.fetch('Campaign', campaignId);
  if (!campaign) return { error: 'NotFound' };
  if (campaign.advertiserId !== actor.id && !actor.admin) return { error: 'Forbidden' };

  const rows = await io.olapSelect('Delivery', {
    where: { campaignId },
    groupBy: ['kind'],
    metrics: [
      { name: 'events', op: 'count' },
      { name: 'cents', op: 'sum', field: 'priceCents' },
      { name: 'people', op: 'count', field: 'userId', distinct: true },
    ],
    limit: 10,
  });

  let impressions = 0;
  let clicks = 0;
  let spendCents = 0;
  let users = 0;
  for (const row of rows) {
    const events = Number(row.events || 0);
    if (String(row.kind) === 'click') {
      clicks += events;
    } else {
      impressions += events;
      spendCents += Number(row.cents || 0);
    }
    const people = Number(row.people || 0);
    if (people > users) users = people;
  }

  return {
    result: {
      campaignId,
      impressions,
      clicks,
      spendCents,
      users,
      ctr: impressions > 0 ? clicks / impressions : 0,
    },
  };
}

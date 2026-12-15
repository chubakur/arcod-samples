// A campaign is one row, one creative object and one Redis snapshot. All
// active campaign ids live under rtb:campaigns; each snapshot under
// rtb:campaign:<id>. The Go bidder reads only Redis, so the snapshot carries
// the targeting and the bid.
export async function createCampaign(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const roles = Array.isArray(actor.roles) ? actor.roles : [];
  if (!roles.includes('advertiser')) return { error: 'Forbidden' };
  const advertiserId = String(actor.id || '');
  const account = await io.fetch('Advertiser', advertiserId);
  if (!account) return { error: 'NotFound' };

  const name = String(input.name || '').trim();
  const placement = String(input.placement || '').trim().toLowerCase();
  const country = String(input.country || '').trim().toUpperCase();
  const category = String(input.category || '').trim().toLowerCase();
  const bidCents = Number(input.bidCents);
  const dailyBudgetCents = Number(input.dailyBudgetCents);
  const creativeHtml = String(input.creativeHtml || '').trim();

  if (name.length < 2 || name.length > 80) return { error: 'Invalid' };
  if (!/^[a-z0-9-]{2,60}$/.test(placement)) return { error: 'Invalid' };
  if (!/^[A-Z]{2}$/.test(country)) return { error: 'Invalid' };
  if (!/^[a-z0-9-]{2,40}$/.test(category)) return { error: 'Invalid' };
  if (!Number.isInteger(bidCents) || bidCents < 1 || bidCents > 1000000) return { error: 'Invalid' };
  if (!Number.isInteger(dailyBudgetCents) || dailyBudgetCents < bidCents || dailyBudgetCents > 100000000) return { error: 'Invalid' };
  if (creativeHtml.length < 10 || creativeHtml.length > 20000) return { error: 'Invalid' };

  const id = await io.new();
  const now = new Date().toISOString();
  const creativeKey = 'creatives/' + id + '.html';
  await io.blobPut(creativeKey, creativeHtml, 'text/html');

  const campaign = {
    id,
    advertiserId,
    advertiserEmail: String(account.email || actor.email || 'advertiser@rtb-exchange.test'),
    name,
    placement,
    country,
    category,
    bidCents,
    dailyBudgetCents,
    spentCents: 0,
    state: 'active',
    lowBudgetAlerted: false,
    creativeKey,
    createdAt: now,
    updatedAt: now,
  };
  await io.insert('Campaign', campaign);

  const snapshot = {
    id,
    advertiserId,
    advertiserEmail: campaign.advertiserEmail,
    name,
    placement,
    country,
    category,
    bidCents,
    dailyBudgetCents,
    state: 'active',
    creativeKey,
  };
  await io.set('rtb:campaign:' + id, JSON.stringify(snapshot));
  const rawIndex = await io.get('rtb:campaigns');
  let ids = [];
  if (rawIndex) {
    try {
      const parsed = typeof rawIndex === 'string' ? JSON.parse(rawIndex) : rawIndex;
      if (Array.isArray(parsed)) ids = parsed.map((value) => String(value));
    } catch (error) {
      ids = [];
    }
  }
  if (!ids.includes(id)) ids.push(id);
  await io.set('rtb:campaigns', JSON.stringify(ids));
  return { result: campaign };
}

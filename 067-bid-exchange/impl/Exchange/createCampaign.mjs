// A campaign and its creative are one ask: the row in SQL, the HTML in S3 at
// creatives/<id>.html. The advertiser is the token, never the body.
export async function createCampaign(input, io) {
  const actor = await io.actor();
  const name = String(input.name || '').trim();
  const country = String(input.country || '').trim().toUpperCase();
  const category = String(input.category || '').trim().toLowerCase();
  const bidCents = Number(input.bidCents);
  const dailyBudgetCents = Number(input.dailyBudgetCents);
  const html = String(input.creativeHtml || '').trim();

  if (name.length < 2 || name.length > 80) return { error: 'Invalid' };
  if (!/^[A-Z]{2}$/.test(country)) return { error: 'Invalid' };
  if (!/^[a-z0-9-]{2,40}$/.test(category)) return { error: 'Invalid' };
  if (!Number.isInteger(bidCents) || bidCents < 1 || bidCents > 1000000) return { error: 'Invalid' };
  if (!Number.isInteger(dailyBudgetCents) || dailyBudgetCents < bidCents || dailyBudgetCents > 100000000) return { error: 'Invalid' };
  if (html.length < 10 || html.length > 20000) return { error: 'Invalid' };

  const id = await io.new();
  const now = new Date().toISOString();
  const creativeKey = 'creatives/' + id + '.html';
  await io.blobPut(creativeKey, html, 'text/html');

  const campaign = {
    id,
    advertiserId: String(actor.id || ''),
    advertiserEmail: String(actor.email || 'advertiser@bid-exchange.test'),
    name,
    country,
    category,
    bidCents,
    dailyBudgetCents,
    spentCents: 0,
    impressions: 0,
    clicks: 0,
    state: 'active',
    creativeKey,
    createdAt: now,
  };
  await io.insert('Campaign', campaign);
  return { result: campaign };
}

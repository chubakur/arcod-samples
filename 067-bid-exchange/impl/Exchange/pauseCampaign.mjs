// The pacing loop closes here. Go counted the spend in Redis and published
// budget_exhausted; the campaign is paused in SQL so the next auction skips it
// before the budget is checked again.
export async function pauseCampaign(input, io) {
  const campaignId = String(input.campaignId || '').trim();
  if (!campaignId) return { result: { paused: false } };

  const campaign = await io.fetch('Campaign', campaignId);
  if (!campaign) return { result: { paused: false } };
  if (String(campaign.state) !== 'active') return { result: { paused: false, duplicate: true } };

  const now = new Date().toISOString();
  await io.update('Campaign', campaignId, { state: 'paused', pausedAt: now });
  await io.mailSend({
    from: 'pacing@bid-exchange.test',
    to: String(campaign.advertiserEmail || 'advertiser@bid-exchange.test'),
    subject: 'Budget exhausted: ' + String(campaign.name || ''),
    text: 'Campaign "' + String(campaign.name || '') + '" spent ' + Number(input.spentCents || 0)
      + ' of ' + Number(input.dailyBudgetCents || campaign.dailyBudgetCents || 0)
      + ' cents today and is paused until tomorrow.' + String.fromCharCode(10),
  });
  return { result: { paused: true } };
}

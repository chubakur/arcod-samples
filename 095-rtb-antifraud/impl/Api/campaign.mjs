export async function campaign(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const roles = Array.isArray(actor.roles) ? actor.roles : [];
  if (!roles.includes('advertiser') && !roles.includes('admin')) return { error: 'Forbidden' };
  const campaignId = String(input.campaignId || '').trim();
  const row = await io.fetch('Campaign', campaignId);
  if (!row) return { error: 'NotFound' };
  const admin = roles.includes('admin') || Boolean(actor.admin);
  if (!admin && String(row.advertiserId) !== String(actor.id)) return { error: 'Forbidden' };
  return { result: row };
}

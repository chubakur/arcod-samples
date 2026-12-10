// One hour of one site. The nomination comes from the sealed S3 plan, so the
// window carries the kW the operator promised, not a number from the request.
export async function openWindow(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const siteId = String(input.siteId || '');
  const hour = Number(input.hour);
  if (!Number.isInteger(hour) || hour < 0 || hour > 23) return { error: 'Invalid' };
  const site = await io.fetch('Site', siteId);
  if (!site) return { error: 'NotFound' };
  const raw = await io.blobGet(String(site.planKey));
  if (!raw) return { error: 'Unavailable' };
  let plan = null;
  try { plan = JSON.parse(raw); } catch (err) { return { error: 'Unavailable' }; }
  const setpoints = (plan && plan.setpointsKw) || [];
  const planKw = Number(setpoints[hour] || 0);
  const id = await io.new();
  const now = new Date().toISOString();
  await io.insert('Window', {
    id,
    siteId,
    hour,
    planKw,
    planKey: String(site.planKey),
    totalWh: 0,
    readings: 0,
    snapshotKey: '',
    state: 'open',
    createdAt: now,
  });
  return {
    result: {
      id, siteId, hour, planKw, totalWh: 0, readings: 0,
      snapshotKey: '', state: 'open', createdAt: now,
    },
  };
}

export async function board(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const roles = Array.isArray(actor.roles) ? actor.roles : [];
  if (!roles.includes('admin')) return { error: 'Forbidden' };
  const carriers = await io.count('Carrier', { where: {} });
  const sites = await io.count('Site', { where: {} });
  const manifests = await io.count('Manifest', { where: {} });
  const disposals = await io.count('Disposal', { where: {} });
  const accepted = await io.count('Disposal', { where: { state: 'accepted' } });
  const partial = await io.count('Disposal', { where: { state: 'partial' } });
  const rejected = await io.count('Disposal', { where: { state: 'rejected' } });
  const acceptedKg = await io.aggregate('Disposal', { field: 'acceptedKg', op: 'sum', where: {} });
  const rejectedKg = await io.aggregate('Disposal', { field: 'rejectedKg', op: 'sum', where: {} });
  const feeCents = await io.aggregate('Disposal', { field: 'feeCents', op: 'sum', where: {} });
  const metricRows = await io.olapSelect('EcoMetric', {
    where: {},
    metrics: [{ name: 'n', op: 'count', field: 'id' }],
  });
  const metrics = Number(((metricRows || [])[0] || {}).n || 0);
  return {
    result: {
      carriers: Number(carriers || 0),
      sites: Number(sites || 0),
      manifests: Number(manifests || 0),
      disposals: Number(disposals || 0),
      accepted: Number(accepted || 0),
      partial: Number(partial || 0),
      rejected: Number(rejected || 0),
      acceptedKg: Number(acceptedKg || 0),
      rejectedKg: Number(rejectedKg || 0),
      feeCents: Number(feeCents || 0),
      metrics,
    },
  };
}

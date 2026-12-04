// Python counted the raw archive; the row is a SQL fact and the tenant points
// at the latest digest object.
export async function finalizeDigest(input, io) {
  const tenantId = String(input.tenantId || '');
  const batchId = String(input.batchId || '');
  const key = String(input.key || '');
  const tenant = await io.fetch('Tenant', tenantId);
  if (!tenant || !key) return { result: { stored: false } };

  const row = {
    id: await io.new(),
    tenantId,
    batchId,
    key,
    events: Number(input.events || 0),
    actors: Number(input.actors || 0),
    bots: Number(input.bots || 0),
    botShare: Number(input.botShare || 0),
    topEvent: String(input.topEvent || ''),
    createdAt: String(input.at || new Date().toISOString()),
  };
  await io.insert('Digest', row);
  await io.update('Tenant', tenantId, { digestKey: key });
  return { result: { stored: true, digestKey: key } };
}

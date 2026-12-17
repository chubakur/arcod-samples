// Writes the site disposal report CSV to S3 from the accepted Disposal rows.
export async function publishReport(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const roles = Array.isArray(actor.roles) ? actor.roles : [];
  if (!roles.includes('regulator') && !roles.includes('admin')) return { error: 'Forbidden' };
  const siteId = String(input.siteId || '').trim();
  if (!siteId) return { error: 'Invalid' };
  const site = await io.fetch('Site', siteId);
  if (!site) return { error: 'NotFound' };
  const found = await io.find('Disposal', { where: { siteId }, limit: 500 });
  const rows = (Array.isArray(found) ? found : ((found && found.items) || []))
    .filter((row) => Number(row.acceptedKg || 0) > 0)
    .sort((a, b) => String(a.reference || '').localeCompare(String(b.reference || '')));
  const lines = ['siteId,siteCode,carrierCode,reference,wasteClass,weightKg,acceptedKg,rejectedKg,state,ticketNo,gate,levyCents,feeCents'];
  for (const row of rows) {
    lines.push([
      row.siteId, row.siteCode, row.carrierCode, row.reference, row.wasteClass,
      row.weightKg, row.acceptedKg, row.rejectedKg, row.state, row.ticketNo,
      row.gate, row.levyCents, row.feeCents,
    ].join(','));
  }
  const key = 'reports/' + siteId + '.csv';
  await io.blobPut(key, lines.join('\n') + '\n', 'text/csv');
  return { result: { siteId, rows: rows.length, key } };
}

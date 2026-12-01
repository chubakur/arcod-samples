// One CSV built from Postgres, stored in S3 and answered as bytes: the archive
// copy and the download are the same rows.
function cell(value) {
  const text = String(value == null ? '' : value);
  return /[",\n]/.test(text) ? '"' + text.replace(/"/g, '""') + '"' : text;
}

export async function exportMembers(input, io) {
  const actor = await io.actor();
  const tenantId = String(input.tenantId || '');
  const tenant = await io.fetch('Tenant', tenantId);
  if (!tenant) return { error: 'NotFound' };
  if (tenant.ownerId !== actor.id && !actor.admin) return { error: 'Forbidden' };

  const rows = await io.find('Member', { where: { tenantId }, limit: 1000 });
  const lines = ['id,email,role,status,joinedAt'];
  for (const row of rows.items) {
    lines.push([row.id, row.email, row.role, row.status, row.joinedAt].map(cell).join(','));
  }
  const csv = Buffer.from(lines.join('\n') + '\n', 'utf8');
  const key = 'exports/' + tenantId + '/' + Date.now() + '.csv';
  await io.blobPutBytes(key, csv, 'text/csv');
  await io.queuePublish('audit', { tenantId, action: 'members.exported' });
  return csv;
}

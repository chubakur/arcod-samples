export async function trialSubjects(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const trialId = String(input.trialId || '');
  const trial = await io.fetch('Trial', trialId);
  if (!trial) return { error: 'NotFound' };
  const page = await io.find('Subject', { where: { trialId }, order: 'code', limit: 500 });
  const rows = (page && page.items) || [];
  const items = rows.map((row) => ({
    id: String(row.id),
    trialId: String(row.trialId),
    site: String(row.site),
    code: String(row.code),
    initials: String(row.initials),
    kit: String(row.kit || ''),
    status: String(row.status),
    createdAt: String(row.createdAt),
    enrolledAt: row.enrolledAt == null ? null : String(row.enrolledAt),
  }));
  return { result: { items, total: items.length } };
}

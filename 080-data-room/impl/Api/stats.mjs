export async function stats(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const rooms = await io.count('Room', { where: { ownerId: actor.id } });
  const documents = await io.count('Document', {});
  const published = await io.count('Document', { where: { phase: 'published' } });
  const flagged = await io.count('Document', { where: { phase: 'flagged' } });
  const bytes = await io.aggregate('Document', { field: 'sizeBytes', op: 'sum' });
  const rows = await io.olapSelect('AuditEvent', { metrics: [{ name: 'audits', op: 'count', field: 'id' }] });
  return {
    result: {
      rooms,
      documents,
      published,
      flagged,
      bytes: Number(bytes || 0),
      audits: Number(((rows || [])[0] || {}).audits || 0),
    },
  };
}

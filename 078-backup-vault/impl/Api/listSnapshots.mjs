export async function listSnapshots(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const sourceId = String(input.sourceId || '');
  if (!sourceId) return { error: 'Invalid' };
  const source = await io.fetch('Source', sourceId);
  if (!source) return { error: 'Invalid' };
  if (source.ownerId !== actor.id) return { error: 'Invalid' };
  const page = await io.find('Snapshot', {
    where: { sourceId, ownerId: actor.id },
    order: 'createdAt desc',
    limit: 100,
  });
  return { result: page.items };
}

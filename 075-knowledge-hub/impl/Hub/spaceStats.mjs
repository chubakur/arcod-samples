export async function spaceStats(input, io) {
  const spaceId = String(input.spaceId || '');
  const space = await io.fetch('Space', spaceId);
  if (!space) return { error: 'NotFound' };
  return {
    result: {
      spaceId,
      documents: await io.count('Document', { where: { spaceId } }),
      indexed: await io.count('Document', { where: { spaceId, phase: 'indexed' } }),
      chunks: await io.count('Chunk', { where: { spaceId } }),
      queries: await io.count('SearchLog', { where: { spaceId } }),
      flagged: await io.count('Document', { where: { spaceId, scanPhase: 'flagged' } }),
    },
  };
}

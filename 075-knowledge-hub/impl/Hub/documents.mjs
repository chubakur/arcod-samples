export async function documents(input, io) {
  const spaceId = String(input.spaceId || '');
  const space = await io.fetch('Space', spaceId);
  if (!space) return { error: 'NotFound' };
  const page = await io.find('Document', { where: { spaceId }, limit: 100 });
  return { result: page.items || [] };
}

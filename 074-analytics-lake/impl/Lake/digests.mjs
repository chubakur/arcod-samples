export async function digests(input, io) {
  const tenantId = String(input.tenantId || '');
  const page = await io.find('Digest', { where: { tenantId }, order: 'createdAt desc', limit: 20 });
  return { result: page.items || [] };
}

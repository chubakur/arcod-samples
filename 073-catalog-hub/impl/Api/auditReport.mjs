export async function auditReport(input, io) {
  const productId = String(input.productId || '');
  const page = await io.find('Audit', { where: { productId }, order: 'createdAt desc', limit: 1 });
  const row = (page.items || [])[0];
  if (!row) return { error: 'NotFound' };
  return { result: row };
}

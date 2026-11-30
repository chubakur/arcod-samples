// The filter and the page are one store query: the body never scans rows.
export async function listSamples(input, io) {
  const status = String(input.status || '').trim();
  const where = status ? { status } : {};
  const page = await io.find('Sample', { where, order: 'createdAt desc', limit: 50 });
  return { result: { items: page.items, next: page.next || null } };
}

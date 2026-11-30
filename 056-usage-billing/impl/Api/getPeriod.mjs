export async function getPeriod(input, io) {
  const id = String(input.id || '');
  const period = id ? await io.fetch('Period', id) : null;
  if (!period) return { error: 'NotFound' };
  return { result: period };
}

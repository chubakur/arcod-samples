export async function work(input, io) {
  const isrc = String(input.isrc || '').trim().toUpperCase();
  if (!isrc) return { error: 'NotFound' };
  const found = await io.find('Work', { where: { isrc }, limit: 1 });
  const row = (Array.isArray(found) ? found[0] : ((found && found.items) || [])[0]);
  if (!row) return { error: 'NotFound' };
  return { result: row };
}

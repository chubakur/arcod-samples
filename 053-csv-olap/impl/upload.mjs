export async function upload(input, io) {
  const id = String(input.id || '');
  if (!id) return { error: 'NotFound' };
  const row = await io.fetch('Upload', id);
  if (!row) return { error: 'NotFound' };
  return { result: row };
}

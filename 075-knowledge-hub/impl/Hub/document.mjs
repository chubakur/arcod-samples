export async function document(input, io) {
  const id = String(input.documentId || '');
  if (!id) return { error: 'NotFound' };
  const row = await io.fetch('Document', id);
  if (!row) return { error: 'NotFound' };
  return { result: row };
}

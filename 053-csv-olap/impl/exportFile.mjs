export async function exportFile(input, io) {
  const id = String(input.id || '');
  const upload = await io.fetch('Upload', id);
  if (!upload) return { error: 'NotFound' };
  const body = await io.blobGet('reports/' + id + '.csv');
  if (body == null) return { error: 'NotFound' };
  return { result: { name: id + '.csv', type: 'text/csv', body: String(body) } };
}

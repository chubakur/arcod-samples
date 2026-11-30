// A published bundle is public and served as the exact JSON bytes from S3,
// with application/json and a bundle.json download name.
export async function bundle(input, io) {
  const projectId = String(input.projectId || '');
  const version = Number.parseInt(String(input.version || ''), 10);
  if (!projectId || !Number.isInteger(version) || version < 1) return { error: 'Invalid' };

  const found = await io.find('Bundle', { where: { projectId, version }, limit: 1 });
  const row = (found.items || [])[0];
  if (!row || row.status !== 'published' || !row.s3Key) return { error: 'NotFound' };
  const bytes = await io.blobGetBytes(row.s3Key);
  if (!bytes) return { error: 'NotFound' };
  return { result: bytes };
}

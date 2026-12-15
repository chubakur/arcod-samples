export async function writeAccessLog(input, io) {
  const id = String(input.id || '');
  if (!id) return { result: { skipped: true } };
  await io.olapAppend('AccessLog', {
    id,
    tenant: String(input.tenant || ''),
    apiKey: String(input.apiKey || ''),
    method: String(input.method || ''),
    path: String(input.path || ''),
    status: Number(input.status || 0),
    size: Number(input.size || 0),
    at: new Date(String(input.at || '')).toISOString(),
  }, { idempotencyKey: id });
  return { result: { stored: true } };
}

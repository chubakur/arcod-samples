export async function forward(input, io) {
  const r = request();
  const key = String((r && r.headers && r.headers['x-api-key']) || input.apiKey || '').trim();
  if (key === '') throw Object.assign(new Error('missing api key'), { error: 'Unauthorized' });
  const record = await io.get('key:' + key);
  if (!record || record.active !== true) {
    throw Object.assign(new Error('unknown or revoked api key'), { error: 'Unauthorized' });
  }
  const minute = Math.floor(Date.now() / 60000);
  const used = await io.counter('quota:' + key + ':' + minute, 1, 120);
  if (used > Number(record.quotaPerMinute)) {
    throw Object.assign(new Error('quota exceeded for ' + record.tenant), { error: 'TooManyRequests' });
  }
  const qs = new URLSearchParams();
  for (const [name, value] of Object.entries((r && r.query) || {})) {
    if (Array.isArray(value)) for (const item of value) qs.append(name, String(item));
    else if (value != null) qs.append(name, String(value));
  }
  const suffix = String((r && r.suffix) || '/');
  const target = suffix + (qs.toString() ? '?' + qs.toString() : '');
  const payload = input.payload == null ? null : String(input.payload);
  const headers = { 'content-type': String((r && r.headers && r.headers['content-type']) || 'application/json') };
  headers['x-tenant'] = String(record.tenant);
  const receipt = await io.call('upstream', r ? r.method : 'GET', target, payload, headers);
  const body = String(receipt && receipt.body != null ? receipt.body : '');
  const status = Number(receipt && receipt.status != null ? receipt.status : 502);
  await io.queuePublish('access', {
    id: String(await io.new()),
    tenant: String(record.tenant),
    apiKey: key,
    method: String(r ? r.method : 'GET'),
    path: String(r ? r.path : '/'),
    status,
    size: Buffer.byteLength(body, 'utf8'),
    at: new Date().toISOString(),
  });
  return { result: { status, body } };
}

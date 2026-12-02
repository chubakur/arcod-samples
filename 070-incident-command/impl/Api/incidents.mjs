export async function incidents(input, io) {
  const serviceId = String(input.serviceId || '').trim();
  if (!serviceId) return { error: 'Invalid' };
  const service = await io.remote('LedgerApi', 'service', { serviceId });
  if (service.status === 404 || !service.body) return { error: 'NotFound' };
  const open = await io.remote('LedgerApi', 'listOpen', { serviceId });
  if (open.status !== 200 || !Array.isArray(open.body)) throw new Error('ledger answered ' + open.status);
  return { result: open.body };
}

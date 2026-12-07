// The FX provider is external and can be down. Catching the failure is the
// documented second half of W048: a missing rate answers the fallback, not a
// 500, and check stays quiet (#111).
export async function quote(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const base = String(input.base || '').trim().toUpperCase();
  const quote = String(input.quote || '').trim().toUpperCase();
  if (!/^[A-Z]{3}$/.test(base) || !/^[A-Z]{3}$/.test(quote)) return { error: 'Invalid' };
  const pair = base + '/' + quote;
  try {
    const answer = await io.remote('Fx', 'rate', { base, quote });
    let body = answer && answer.body;
    if (typeof body === 'string') body = JSON.parse(body);
    const rateBps = Number(body && body.rateBps);
    if (Number.isFinite(rateBps) && rateBps > 0) {
      return { result: { pair, rateBps: Math.round(rateBps), source: 'fx' } };
    }
  } catch (error) {
    // fall through to the documented fallback
  }
  return { result: { pair, rateBps: 10000, source: 'fallback' } };
}

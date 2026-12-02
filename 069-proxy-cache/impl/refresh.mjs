// The consumer owns the refresh: fetch the upstream, replace the cache entry,
// and append one metric. A thrown error is the retry signal; the old entry
// stays readable while the queue retries.
async function refreshFetch(io, symbol) {
  const started = Date.now();
  const answer = await io.call('upstream', 'GET', '/quote/' + encodeURIComponent(symbol), null, {});
  const latencyMs = Date.now() - started;
  if (!answer || Number(answer.status) !== 200) {
    throw new Error('upstream answered ' + (answer ? answer.status : 0));
  }
  return { quote: JSON.parse(String(answer.body)), latencyMs };
}

export async function refresh(input, io) {
  const symbol = String(input.symbol || '').trim().toUpperCase();
  if (!symbol) return { result: false };

  const fetched = await refreshFetch(io, symbol);
  const saved = {
    symbol,
    price: Number(fetched.quote.price),
    currency: String(fetched.quote.currency || 'USD'),
    asOf: String(fetched.quote.asOf || new Date().toISOString()),
    fetchedAt: Date.now(),
  };
  await io.save('quote:' + symbol, { b: JSON.stringify(saved), h: null });
  await io.olapAppend('CacheEvent', {
    id: await io.new(),
    symbol,
    outcome: 'refresh',
    ageSeconds: 0,
    latencyMs: fetched.latencyMs,
    at: new Date().toISOString(),
  });
  return { result: true };
}

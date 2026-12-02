// Fresh for QUOTE_FRESH seconds, stale for QUOTE_STALE more; a stale hit is
// served immediately and a refresh job is published. A cold key waits for the
// upstream, because there is nothing to serve yet.
const QUOTE_FRESH = 3;
const QUOTE_STALE = 30;

function quoteParse(record) {
  if (!record || !record.b) return null;
  try {
    const value = JSON.parse(String(record.b));
    return value && typeof value === 'object' ? value : null;
  } catch (error) {
    return null;
  }
}

async function quoteFetch(io, symbol) {
  const started = Date.now();
  const answer = await io.call('upstream', 'GET', '/quote/' + encodeURIComponent(symbol), null, {});
  const latencyMs = Date.now() - started;
  if (!answer || Number(answer.status) !== 200) {
    return { error: 'upstream answered ' + (answer ? answer.status : 0), latencyMs };
  }
  try {
    return { quote: JSON.parse(String(answer.body)), latencyMs };
  } catch (error) {
    return { error: 'upstream body is not JSON', latencyMs };
  }
}

async function quoteRecord(io, symbol, outcome, ageSeconds, latencyMs) {
  await io.olapAppend('CacheEvent', {
    id: await io.new(),
    symbol,
    outcome,
    ageSeconds,
    latencyMs,
    at: new Date().toISOString(),
  });
}

function quoteView(entry, cache, ageSeconds) {
  return {
    symbol: entry.symbol,
    price: entry.price,
    currency: entry.currency,
    asOf: entry.asOf,
    cache,
    ageSeconds,
  };
}

export async function quote(input, io) {
  const symbol = String(input.symbol || '').trim().toUpperCase();
  if (!symbol) return { error: 'Invalid' };

  const key = 'quote:' + symbol;
  const now = Date.now();
  const entry = quoteParse(await io.load(key));

  if (entry) {
    const ageSeconds = Math.max(0, Math.floor((now - Number(entry.fetchedAt || 0)) / 1000));
    if (ageSeconds <= QUOTE_FRESH) {
      await quoteRecord(io, symbol, 'hit', ageSeconds, 0);
      return { result: quoteView(entry, 'hit', ageSeconds) };
    }
    if (ageSeconds <= QUOTE_FRESH + QUOTE_STALE) {
      await io.queuePublish('quote_refresh', { symbol });
      await quoteRecord(io, symbol, 'stale', ageSeconds, 0);
      return { result: quoteView(entry, 'stale', ageSeconds) };
    }
  }

  const fetched = await quoteFetch(io, symbol);
  if (fetched.error) {
    await quoteRecord(io, symbol, 'error', 0, fetched.latencyMs);
    return { error: 'Unavailable' };
  }
  const saved = {
    symbol,
    price: Number(fetched.quote.price),
    currency: String(fetched.quote.currency || 'USD'),
    asOf: String(fetched.quote.asOf || new Date().toISOString()),
    fetchedAt: Date.now(),
  };
  await io.save(key, { b: JSON.stringify(saved), h: null });
  await quoteRecord(io, symbol, 'miss', 0, fetched.latencyMs);
  return { result: quoteView(saved, 'miss', 0) };
}

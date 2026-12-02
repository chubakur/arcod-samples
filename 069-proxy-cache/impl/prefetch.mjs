export async function prefetch(input, io) {
  const symbol = String(input.symbol || '').trim().toUpperCase();
  if (!symbol) return { error: 'Invalid' };
  const afterSeconds = Number.isFinite(Number(input.afterSeconds)) ? Math.max(0, Math.floor(Number(input.afterSeconds))) : 2;
  const scheduled = await io.queuePublishLater('quote_refresh', { symbol }, afterSeconds);
  return { result: { symbol, afterSeconds, scheduled } };
}

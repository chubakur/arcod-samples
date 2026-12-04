// Exact cosine over the chunk rows of one space. It is a bounded scan by
// design: the response reports scanned and tookMs, so nobody mistakes this for
// an ANN index.
export async function search(input, io) {
  const apiKey = String(input.apiKey || '').trim();
  const term = String(input.query || '').trim();
  const topK = Number(input.topK == null ? 5 : input.topK);
  if (!apiKey || !term) return { error: 'Invalid' };
  if (!Number.isInteger(topK) || topK < 1 || topK > 20) return { error: 'Invalid' };

  const page = await io.find('Space', { where: { apiKey }, limit: 1 });
  const space = (page.items || [])[0];
  if (!space) return { error: 'NotFound' };

  let ranked;
  try {
    ranked = await khSearch(io, space, term, topK);
  } catch (error) {
    return { error: 'Unavailable' };
  }
  const now = new Date().toISOString();
  await io.insert('SearchLog', {
    id: await io.new(),
    spaceId: space.id,
    term,
    hits: ranked.hits.length,
    topScore: ranked.hits.length > 0 ? ranked.hits[0].score : 0,
    tookMs: ranked.tookMs,
    createdAt: now,
  });
  return { result: { term, hits: ranked.hits, scanned: ranked.scanned, tookMs: ranked.tookMs } };
}

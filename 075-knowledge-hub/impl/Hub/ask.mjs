export async function ask(input, io) {
  const apiKey = String(input.apiKey || '').trim();
  const question = String(input.question || '').trim();
  const topK = Number(input.topK == null ? 3 : input.topK);
  if (!apiKey || !question) return { error: 'Invalid' };
  if (!Number.isInteger(topK) || topK < 1 || topK > 10) return { error: 'Invalid' };

  const page = await io.find('Space', { where: { apiKey }, limit: 1 });
  const space = (page.items || [])[0];
  if (!space) return { error: 'NotFound' };

  let ranked;
  try {
    ranked = await khSearch(io, space, question, topK);
  } catch (error) {
    return { error: 'Unavailable' };
  }
  let answer = 'No indexed sources matched the question.';
  let promptTokens = 0;
  let completionTokens = 0;
  if (ranked.hits.length > 0) {
    const system = 'Answer the question using only the numbered sources. '
      + 'Cite every claim as [n]. If the sources do not contain the answer, say so.';
    const user = 'Question: ' + question + String.fromCharCode(10) + String.fromCharCode(10)
      + 'Sources:' + String.fromCharCode(10) + khContext(ranked.hits);
    let reply;
    try {
      reply = await io.chat([{ role: 'user', content: user }], system);
    } catch (error) {
      return { error: 'Unavailable' };
    }
    answer = String((reply && reply.content) || '').trim() || 'The model returned an empty answer.';
    const usage = (reply && reply.usage) || {};
    promptTokens = Math.max(0, Number(usage.prompt || 0));
    completionTokens = Math.max(0, Number(usage.completion || 0));
  }

  const now = new Date().toISOString();
  await io.insert('SearchLog', {
    id: await io.new(),
    spaceId: space.id,
    term: question,
    hits: ranked.hits.length,
    topScore: ranked.hits.length > 0 ? ranked.hits[0].score : 0,
    tookMs: ranked.tookMs,
    createdAt: now,
  });
  return {
    result: {
      answer,
      citations: ranked.hits,
      promptTokens,
      completionTokens,
      tookMs: ranked.tookMs,
    },
  };
}

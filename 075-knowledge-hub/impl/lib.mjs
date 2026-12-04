// Shared by the Hub bodies. The build prepends this file once, so these names
// are top-level functions beside the generated handlers (A093 keeps them
// unique). No imports: a body is spliced into the service module.
function khDot(left, right) {
  let sum = 0;
  const width = Math.min(left.length, right.length);
  for (let index = 0; index < width; index += 1) sum += Number(left[index] || 0) * Number(right[index] || 0);
  return sum;
}

function khNorm(vector) {
  let sum = 0;
  for (const value of vector) sum += Number(value || 0) * Number(value || 0);
  return Math.sqrt(sum);
}

async function khChunks(io, spaceId) {
  const rows = [];
  let cursor = null;
  do {
    const query = { where: { spaceId }, limit: 500 };
    if (cursor) query.cursor = cursor;
    const page = await io.find('Chunk', query);
    for (const row of page.items || []) rows.push(row);
    cursor = page.next || null;
  } while (cursor && rows.length < 5000);
  return rows;
}

async function khSearch(io, space, term, topK) {
  const started = Date.now();
  const embedded = await io.embed(term);
  const query = Array.isArray(embedded) && Array.isArray(embedded[0]) ? embedded[0] : [];
  const qNorm = khNorm(query);
  const rows = await khChunks(io, space.id);
  const scored = [];
  for (const row of rows) {
    const vector = Array.isArray(row.vector) ? row.vector : [];
    const norm = khNorm(vector);
    const score = qNorm > 0 && norm > 0 ? khDot(query, vector) / (qNorm * norm) : 0;
    scored.push({
      documentId: String(row.documentId || ''),
      title: String(row.title || ''),
      ordinal: Number(row.ordinal || 0),
      text: String(row.text || ''),
      score: Math.round(score * 1000000) / 1000000,
    });
  }
  scored.sort((left, right) => right.score - left.score || left.documentId.localeCompare(right.documentId) || left.ordinal - right.ordinal);
  const hits = scored.slice(0, Math.max(1, topK));
  return { hits, scanned: rows.length, tookMs: Date.now() - started };
}

function khContext(hits) {
  return hits.map((hit, index) => {
    const body = hit.text.length > 700 ? hit.text.slice(0, 700) + '...' : hit.text;
    return '[' + (index + 1) + '] ' + hit.title + ' (chunk ' + hit.ordinal + '): ' + body;
  }).join(String.fromCharCode(10) + String.fromCharCode(10));
}

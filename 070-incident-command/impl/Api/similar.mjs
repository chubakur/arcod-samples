// Cosine over the embedder's vectors. Candidates are the open incidents of the
// same service: the desk is asking "have we seen this before, right now".
function simCosine(a, b) {
  let dot = 0;
  let na = 0;
  let nb = 0;
  const n = Math.min(a.length, b.length);
  for (let i = 0; i < n; i += 1) {
    dot += a[i] * b[i];
    na += a[i] * a[i];
    nb += b[i] * b[i];
  }
  if (na === 0 || nb === 0) return 0;
  return dot / (Math.sqrt(na) * Math.sqrt(nb));
}

export async function similar(input, io) {
  const incidentId = String(input.incidentId || '').trim();
  const view = await io.remote('LedgerApi', 'incident', { incidentId });
  if (view.status === 404 || !view.body) return { error: 'NotFound' };
  const incident = view.body;
  const open = await io.remote('LedgerApi', 'listOpen', { serviceId: String(incident.serviceId) });
  const rows = open.status === 200 && Array.isArray(open.body) ? open.body : [];
  const others = rows.filter((row) => row.id !== incidentId);
  if (others.length === 0) return { result: [] };

  const texts = [String(incident.title)].concat(others.map((row) => String(row.title)));
  let vectors;
  try {
    vectors = await io.embed(texts);
  } catch (err) {
    return { error: 'Unavailable' };
  }
  if (!Array.isArray(vectors) || vectors.length !== texts.length) return { error: 'Unavailable' };

  const scored = others.map((row, index) => ({
    incidentId: String(row.id),
    title: String(row.title),
    score: Number(simCosine(vectors[0], vectors[index + 1]).toFixed(4)),
  }));
  scored.sort((a, b) => b.score - a.score);
  return { result: scored.slice(0, 3) };
}

// Consumer 1. The Go splitter sends a JSON array of {key,text,words}. The
// (projectId, msgKey) unique key and the find-before-insert make an import
// replay insert nothing; the import row records the final counters.
export async function ingest(input, io) {
  const importId = String(input.importId || '');
  const projectId = String(input.projectId || '');
  const payload = String(input.payload || '');
  if (!importId || !projectId) return { result: { skipped: true } };

  const project = await io.fetch('Project', projectId);
  if (!project) return { result: { skipped: true } };

  let entries = [];
  try {
    entries = JSON.parse(payload);
  } catch (err) {
    throw new Error('segmented payload is not JSON: ' + String(err && err.message ? err.message : err));
  }
  if (!Array.isArray(entries)) throw new Error('segmented payload is not a list');

  const now = new Date().toISOString();
  let inserted = 0;
  let rows = 0;
  let words = 0;
  for (const entry of entries) {
    const msgKey = String((entry && entry.msgKey) || (entry && entry.key) || '').trim();
    const sourceText = String((entry && entry.text) || '').trim();
    if (!msgKey || !sourceText) continue;
    rows += 1;
    words += Number(entry.words || 0);

    const found = await io.find('Translation', {
      where: { projectId, msgKey },
      limit: 1,
    });
    if ((found.items || []).length > 0) continue;

    const row = {
      id: await io.new(),
      projectId,
      msgKey,
      sourceText,
      translatedText: '',
      words: Number(entry.words || 0),
      score: 0,
      issues: [],
      updatedAt: now,
      createdAt: now,
    };
    row.status = 'new';
    await io.insert('Translation', row);
    inserted += 1;
  }

  await io.update('ImportJob', importId, {
    status: 'done',
    rows,
    words,
    completedAt: new Date().toISOString(),
  });
  return { result: { inserted, rows, words } };
}

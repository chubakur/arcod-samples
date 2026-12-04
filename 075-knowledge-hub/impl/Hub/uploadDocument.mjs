// The original text is the object of record. The row carries its digest and
// the queue carries a pointer, so neither the broker nor Postgres holds the
// document twice.
const MAX_BYTES = 200000;

export async function uploadDocument(input, io) {
  const apiKey = String(input.apiKey || '').trim();
  const title = String(input.title || '').trim();
  const text = String(input.text || '');
  const sourceUrl = String(input.sourceUrl || '').trim();
  if (!apiKey || !title || !text.trim()) return { error: 'Invalid' };
  if (text.length > MAX_BYTES || title.length > 200) return { error: 'Invalid' };

  const page = await io.find('Space', { where: { apiKey }, limit: 1 });
  const space = (page.items || [])[0];
  if (!space) return { error: 'NotFound' };

  const id = await io.new();
  const now = new Date().toISOString();
  const blobKey = 'docs/' + space.id + '/' + id + '.txt';
  const sha256 = await io.digest('sha256', text);
  await io.blobPut(blobKey, text, 'text/plain');

  const row = {
    id,
    spaceId: space.id,
    title,
    sourceUrl,
    blobKey,
    sha256,
    bytes: text.length,
    chunkCount: 0,
    phase: 'stored',
    scanPhase: 'pending',
    scanRisk: 0,
    scanFindings: '',
    scanKey: '',
    createdAt: now,
    indexedAt: null,
  };
  await io.insert('Document', row);

  const fresh = await io.fetch('Space', space.id);
  if (fresh) {
    await io.update('Space', space.id, {
      documentCount: Number(fresh.documentCount || 0) + 1,
    });
  }

  await io.queuePublish('doc_stored', {
    documentId: id,
    spaceId: space.id,
    blobKey,
    title,
    at: now,
  });
  return { result: { id, phase: 'stored', blobKey, sha256 } };
}

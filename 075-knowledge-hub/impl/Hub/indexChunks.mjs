// One model call for the whole document. The vector rows are deterministic by
// (documentId, ordinal), so a retried job overwrites instead of duplicating.
export async function indexChunks(input, io) {
  const documentId = String(input.documentId || '');
  const spaceId = String(input.spaceId || '');
  const chunkKey = String(input.chunkKey || '');
  if (!documentId || !spaceId || !chunkKey) return { result: { indexed: 0, skipped: true } };

  const raw = await io.blobGet(chunkKey);
  if (!raw) return { result: { indexed: 0, skipped: true, reason: 'chunk file missing' } };
  let file;
  try {
    file = JSON.parse(String(raw));
  } catch (error) {
    return { result: { indexed: 0, skipped: true, reason: 'bad chunk file' } };
  }
  const chunks = Array.isArray(file.chunks) ? file.chunks : [];
  if (chunks.length === 0) {
    await io.update('Document', documentId, { phase: 'empty', chunkCount: 0 });
    return { result: { indexed: 0, skipped: true, reason: 'no chunks' } };
  }

  const vectors = await io.embed(chunks.map((chunk) => String(chunk.text || '')));
  const now = new Date().toISOString();
  let indexed = 0;
  for (let position = 0; position < chunks.length; position += 1) {
    const chunk = chunks[position];
    const ordinal = Number(chunk.ordinal == null ? position : chunk.ordinal);
    const id = documentId + ':' + ordinal;
    const row = {
      id,
      documentId,
      spaceId,
      title: String(file.title || ''),
      ordinal,
      text: String(chunk.text || ''),
      words: Number(chunk.words || 0),
      vector: Array.isArray(vectors[position]) ? vectors[position].map(Number) : [],
      createdAt: now,
    };
    const existing = await io.fetch('Chunk', id);
    if (existing) await io.update('Chunk', id, row);
    else await io.insert('Chunk', row);
    indexed += 1;
  }

  await io.update('Document', documentId, {
    phase: 'indexed',
    chunkCount: indexed,
    indexedAt: now,
  });
  const fresh = await io.fetch('Space', spaceId);
  if (fresh) {
    await io.update('Space', spaceId, {
      chunkCount: await io.count('Chunk', { where: { spaceId } }),
    });
  }
  return { result: { indexed, vectors: vectors.length } };
}

// A space and its API key. The demo creates spaces over HTTP; production puts
// the same operation behind the identity provider.
export async function createSpace(input, io) {
  const name = String(input.name || '').trim();
  const email = String(input.ownerEmail || '').trim();
  if (!name || !email || name.length > 120) return { error: 'Invalid' };

  const id = await io.new();
  const apiKey = 'kb_' + id.replace(/-/g, '').slice(0, 24);
  const now = new Date().toISOString();
  const row = {
    id,
    name,
    apiKey,
    ownerEmail: email,
    documentCount: 0,
    chunkCount: 0,
    queryCount: 0,
    flaggedCount: 0,
    createdAt: now,
  };
  try {
    await io.insert('Space', row);
  } catch (error) {
    const code = String((error && (error.error || error.code || error.name)) || '');
    if (code === 'Conflict') return { error: 'Conflict' };
    throw error;
  }
  await io.mailSend({
    from: 'hub@knowledge.test',
    to: email,
    subject: 'Knowledge space created: ' + name,
    text: 'Space ' + id + ' is ready.' + String.fromCharCode(10)
      + 'Use this API key for uploads and searches: ' + apiKey + String.fromCharCode(10),
  });
  return { result: { id, name, apiKey, ownerEmail: email } };
}

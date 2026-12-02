// The document is stored in S3 as bytes and its SHA-256 goes into the row, so
// the certificate and the guard can refer to the exact text without carrying it
// through every queue message.
const SEAL_EMAIL = /^[^\s@]+@[^\s@]+\.[^\s@]+$/;

function sealSha256(text) {
  try {
    if (typeof createHash === 'function') return createHash('sha256').update(String(text), 'utf8').digest('hex');
  } catch (error) {
    // fall through to the portable checksum; the guard marks it as not SHA-256
  }
  return 'fnv:' + sealFnv32(text);
}

function sealFnv32(text) {
  let hash = 0x811c9dc5;
  const value = String(text);
  for (let i = 0; i < value.length; i += 1) {
    hash ^= value.charCodeAt(i);
    hash = Math.imul(hash, 0x01000193) >>> 0;
  }
  return hash.toString(16).padStart(8, '0');
}

export async function createEnvelope(input, io) {
  const actor = await io.actor();
  const title = String(input.title || '').trim();
  const documentText = String(input.documentText || '');
  const ownerEmail = String(input.ownerEmail || '').trim().toLowerCase();

  if (!title || title.length > 160) return { error: 'Invalid' };
  if (documentText.length < 20 || documentText.length > 20000) return { error: 'Invalid' };
  if (!SEAL_EMAIL.test(ownerEmail) || ownerEmail.length > 160) return { error: 'Invalid' };

  const id = await io.new();
  const now = new Date().toISOString();
  const documentKey = 'documents/' + id + '.txt';
  const documentSha = sealSha256(documentText);
  await io.blobPutBytes(documentKey, Buffer.from(documentText, 'utf8'), 'text/plain; charset=utf-8');

  const envelope = {
    id,
    ownerId: actor.id,
    title,
    documentKey,
    documentSha,
    state: 'draft',
    currentIndex: 0,
    signerCount: 0,
    ownerEmail,
    expiresAt: null,
    createdAt: now,
    completedAt: null,
    certificateKey: '',
  };
  await io.insert('Envelope', envelope);
  return { result: envelope };
}

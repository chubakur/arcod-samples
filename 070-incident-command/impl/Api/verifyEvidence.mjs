// Verification recomputes both links: the file hash and the chain hash that
// binds it to the previous seal. A single byte changed in any object breaks
// every seal after it, and the reply names the first broken link.
async function verifyDigest(text) {
  const digest = await crypto.subtle.digest('SHA-256', new TextEncoder().encode(String(text)));
  return Array.from(new Uint8Array(digest)).map((b) => b.toString(16).padStart(2, '0')).join('');
}

export async function verifyEvidence(input, io) {
  const evidenceId = String(input.evidenceId || '').trim();
  const row = await io.remote('LedgerApi', 'evidence', { evidenceId });
  if (row.status === 404 || !row.body) return { error: 'NotFound' };
  const record = row.body;
  if (!record.sealedAt) return { error: 'Invalid' };

  let text;
  try {
    text = await io.blobGet(String(record.key || ''));
  } catch (err) {
    return { error: 'Unavailable' };
  }
  if (text === null || text === undefined) return { error: 'Unavailable' };

  const fresh = await verifyDigest(text);
  const chained = await verifyDigest(String(record.prev || '') + ':' + fresh);
  return {
    result: {
      ok: fresh === record.sha256 && chained === record.chain,
      stored: String(record.sha256 || ''),
      fresh,
      chain: String(record.chain || ''),
    },
  };
}

// The seal is computed here because a Node body has crypto.subtle; a Go body
// may not import crypto/sha256 and a Python body may not import hashlib
// (#91, #100). The chain is prev:file, so changing any object breaks the link
// the next seal recorded.
export async function seal(input, io) {
  const evidenceId = String(input.evidenceId || '');
  const incidentId = String(input.incidentId || '');
  const row = await io.remote('LedgerApi', 'evidence', { evidenceId });
  if (row.status !== 200 || !row.body) return { ok: true, skipped: true };
  const record = row.body;
  if (record.sealedAt) return { ok: true, sealed: true, evidenceId };

  let text;
  try {
    text = await io.blobGet(String(record.key || ''));
  } catch (err) {
    throw new Error('evidence object is unreadable');
  }
  if (text === null || text === undefined) throw new Error('evidence object is missing');

  const digest = await crypto.subtle.digest('SHA-256', new TextEncoder().encode(String(text)));
  const sha = Array.from(new Uint8Array(digest)).map((b) => b.toString(16).padStart(2, '0')).join('');

  // The previous link is the newest *sealed* row of this incident, read at
  // seal time: rows are created before this job runs, so creation cannot know
  // it. Two seals racing for the same previous link would fork the chain; the
  // upload path waits for a seal before the next file, and a fork is a gap,
  // not a silent rewrite.
  const list = await io.remote('LedgerApi', 'listEvidence', { incidentId });
  const rows = list.status === 200 && Array.isArray(list.body) ? list.body : [];
  let prev = '';
  for (const row of rows) {
    if (row.id === evidenceId) continue;
    if (!row.sealedAt || !row.chain) continue;
    if (String(row.createdAt) >= String(record.createdAt)) continue;
    prev = String(row.chain);
  }

  const chained = await crypto.subtle.digest(
    'SHA-256',
    new TextEncoder().encode(prev + ':' + sha),
  );
  const chain = Array.from(new Uint8Array(chained)).map((b) => b.toString(16).padStart(2, '0')).join('');

  const saved = await io.remote('LedgerApi', 'setSeal', { evidenceId, prev, sha256: sha, chain });
  if (saved.status !== 200) throw new Error('ledger answered ' + saved.status);
  await io.publish('incident:' + incidentId, { type: 'sealed', incidentId, evidenceId, sha256: sha });
  return { ok: true, evidenceId, sha256: sha };
}

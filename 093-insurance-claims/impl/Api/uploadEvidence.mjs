const EVIDENCE_TYPES = ['image/png', 'image/jpeg', 'application/pdf'];

export async function uploadEvidence(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const roles = Array.isArray(actor.roles) ? actor.roles : [];
  if (!roles.includes('policyholder')) return { error: 'Forbidden' };
  const email = String(actor.email || '').trim().toLowerCase();
  const claimId = String(input.claimId || '');
  const row = await io.fetch('Claim', claimId);
  if (!row) return { error: 'NotFound' };
  if (String(row.holderEmail || '').toLowerCase() !== email) return { error: 'Forbidden' };
  if (String(row.state) !== 'draft') return { error: 'Conflict' };

  const contentType = String(input.contentType || '');
  if (!EVIDENCE_TYPES.includes(contentType)) return { error: 'Invalid' };
  const buffer = Buffer.from(String(input.content || ''), 'base64');
  if (buffer.length < 8 || buffer.length > 2 * 1024 * 1024) return { error: 'Invalid' };
  const rawName = String(input.filename || 'photo').replace(/[^A-Za-z0-9._-]/g, '_').slice(0, 60);
  const ext = contentType === 'image/png' ? '.png'
    : contentType === 'image/jpeg' ? '.jpg'
      : '.pdf';
  const name = rawName.endsWith(ext) ? rawName : rawName + ext;
  const key = 'evidence/' + claimId + '/' + name;
  await io.blobPutBytes(key, buffer, contentType);

  const keys = Array.isArray(row.evidenceKeys) ? row.evidenceKeys.map(String) : [];
  if (!keys.includes(key)) keys.push(key);
  await io.update('Claim', claimId, {
    evidenceKeys: keys,
    evidenceCount: keys.length,
    updatedAt: new Date().toISOString(),
  });
  return { result: { claimId, key, bytes: buffer.length, evidenceCount: keys.length } };
}

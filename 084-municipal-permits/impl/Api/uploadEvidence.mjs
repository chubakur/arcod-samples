// A bytes parameter travels as base64 text. The body decodes it, keeps the
// bytes intact in S3, and appends the key to the row so the Go inspector gets
// the list in one message.
const TYPES = ['image/png', 'image/jpeg', 'application/pdf'];

export async function uploadEvidence(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const applicationId = String(input.applicationId || '');
  if (!applicationId) return { error: 'Invalid' };
  const row = await io.fetch('Application', applicationId);
  if (!row) return { error: 'NotFound' };
  if (String(row.applicantId) !== String(actor.id) && !actor.admin) return { error: 'Forbidden' };
  if (row.status === 'approved' || row.status === 'rejected') return { error: 'Invalid' };

  const contentType = String(input.contentType || '');
  if (!TYPES.includes(contentType)) return { error: 'Invalid' };
  const buffer = Buffer.from(String(input.content || ''), 'base64');
  if (buffer.length < 8 || buffer.length > 2 * 1024 * 1024) return { error: 'Invalid' };

  const rawName = String(input.filename || 'evidence').replace(/[^A-Za-z0-9._-]/g, '_').slice(0, 60);
  const ext = contentType === 'image/png' ? '.png'
    : contentType === 'image/jpeg' ? '.jpg'
      : contentType === 'application/pdf' ? '.pdf' : '';
  const name = rawName.endsWith(ext) ? rawName : rawName + ext;
  const key = 'evidence/' + applicationId + '/' + name;
  await io.blobPutBytes(key, buffer, contentType);

  const keys = Array.isArray(row.evidenceKeys) ? row.evidenceKeys.map(String) : [];
  if (!keys.includes(key)) keys.push(key);
  await io.update('Application', applicationId, {
    evidenceKeys: keys,
    evidenceCount: keys.length,
    updatedAt: new Date().toISOString(),
  });
  return { result: { applicationId, key, bytes: buffer.length, evidenceCount: keys.length } };
}

import { subjectHash } from './lib/subject.mjs';

// A request is a hash and a fingerprint, nothing more. The salt is a deployment
// constant; the hash itself comes from the hash capability (sha256), so the
// address is never stored and two runtimes hash the same subject identically.

function mask(email) {
  const at = email.indexOf('@');
  if (at <= 0) return '***';
  return email.slice(0, 1) + '***@' + email.slice(at + 1);
}

export async function create(input, io) {
  const email = String(input.subjectEmail || '').trim().toLowerCase();
  const reason = String(input.reason || '').trim() || 'data-subject request';
  if (email.length < 5 || email.length > 254 || !/^[^@\s]+@[^@\s]+\.[^@\s]+$/.test(email)) {
    return { error: 'Invalid' };
  }

  const hash = await subjectHash(io, email);

  // One live request per subject. A certified request is history: the next ask
  // creates a new one, because the subject may have come back after new data.
  const found = await io.find('ErasureRequest', { where: { subjectHash: hash }, limit: 50 });
  const rows = (found && found.items) || [];
  const live = rows.find((row) => row.state === 'pending' || row.state === 'erasing' || row.state === 'erased');
  if (live) return { error: 'Conflict' };

  const now = new Date().toISOString();
  const record = {
    id: await io.new(),
    subjectHash: hash,
    subjectLabel: mask(email),
    reason,
    state: 'pending',
    datasets: 3,
    rowsDeleted: 0,
    attempts: 0,
    reportKey: '',
    certificate: '',
    createdAt: now,
    updatedAt: now
  };
  await io.insert('ErasureRequest', record);
  await io.queuePublish('erase', { requestId: record.id });
  return { result: record };
}

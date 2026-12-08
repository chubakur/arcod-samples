// One verdict, once. The counter with a ttl is the dedupe marker a redelivered
// queue message hits; the row is updated only by the first delivery.
export async function finalize(input, io) {
  const documentId = String(input.documentId || '');
  if (!documentId) return { result: { ok: false } };
  const seen = await io.counter('scan:' + documentId, 1, 900);
  if (Number(seen) > 1) return { result: { ok: true, duplicate: true } };

  const doc = await io.fetch('Document', documentId);
  if (!doc) return { result: { ok: false } };
  const verdict = String(input.verdict || 'clean') === 'flagged' ? 'flagged' : 'clean';
  const inspectorSha256 = String(input.sha256 || '');
  const digestMatch = inspectorSha256 !== '' && inspectorSha256 === doc.sha256;
  const scanNote = String(input.findings || '');
  const now = new Date().toISOString();
  await io.update('Document', documentId, {
    phase: digestMatch ? verdict : 'flagged',
    inspectorSha256,
    digestMatch,
    scanNote: digestMatch ? scanNote : 'digest mismatch between Node and Go',
    updatedAt: now,
  });

  if (!digestMatch) {
    const room = await io.fetch('Room', doc.roomId);
    if (room && room.ownerEmail) {
      await io.mailSend({
        from: 'vault@data-room.test',
        to: String(room.ownerEmail),
        subject: 'Data room: digest mismatch on ' + doc.filename,
        text: 'Node read ' + doc.sha256 + String.fromCharCode(10)
          + 'Go read ' + inspectorSha256 + String.fromCharCode(10),
      });
    }
    return { result: { ok: true, phase: 'flagged', digestMatch } };
  }

  if (verdict === 'flagged') {
    const room = await io.fetch('Room', doc.roomId);
    if (room && room.ownerEmail) {
      await io.mailSend({
        from: 'vault@data-room.test',
        to: String(room.ownerEmail),
        subject: 'Data room: document flagged — ' + doc.filename,
        text: 'The inspector found: ' + scanNote + String.fromCharCode(10),
      });
    }
  }
  return { result: { ok: true, phase: verdict, digestMatch } };
}

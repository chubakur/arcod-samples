// The Go archiver answers with the object key and the hash. This job makes the
// room durable and mails the owner the proof.
const TR_FINAL_NL = String.fromCharCode(10);

export async function finalizeArchive(input, io) {
  const roomId = String(input.roomId || '');
  const room = await io.fetch('Room', roomId);
  if (!room) return { result: { skipped: true } };
  if (room.phase !== 'archiving') return { result: { skipped: true } };

  const now = new Date().toISOString();
  await io.update('Room', roomId, {
    phase: 'archived',
    archiveKey: String(input.key || ''),
    archiveHash: String(input.hash || ''),
    archiveBytes: Number(input.bytes || 0),
    archivedAt: now,
    updatedAt: now,
  });
  await io.mailSend({
    from: 'rooms@teamroom.test',
    to: String(input.ownerEmail || room.ownerEmail || ''),
    subject: 'Archive ready: ' + room.title,
    text: 'The room "' + room.title + '" is archived.' + TR_FINAL_NL
      + 'Object: ' + String(input.key || '') + TR_FINAL_NL
      + 'SHA-256: ' + String(input.hash || '') + TR_FINAL_NL
      + 'Bytes: ' + Number(input.bytes || 0) + TR_FINAL_NL,
  });
  return { result: { archived: true, key: String(input.key || '') } };
}

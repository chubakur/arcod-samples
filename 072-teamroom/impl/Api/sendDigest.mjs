// The Python consumer answers with the digest text. This job stores it on the
// room and mails the owner; the counters arrive only to be quoted.
const TR_DIGEST_NL = String.fromCharCode(10);

export async function sendDigest(input, io) {
  const roomId = String(input.roomId || '');
  const room = await io.fetch('Room', roomId);
  if (!room) return { result: { skipped: true } };
  const text = String(input.text || '');
  await io.update('Room', roomId, { digest: text, updatedAt: new Date().toISOString() });
  await io.mailSend({
    from: 'rooms@teamroom.test',
    to: String(input.ownerEmail || room.ownerEmail || ''),
    subject: 'Digest: ' + room.title,
    text: text + TR_DIGEST_NL + TR_DIGEST_NL
      + 'Comments: ' + Number(input.comments || 0) + ', attachments: ' + Number(input.attachments || 0) + TR_DIGEST_NL,
  });
  return { result: { stored: true, comments: Number(input.comments || 0) } };
}

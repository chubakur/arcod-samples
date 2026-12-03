// The owner freezes the room. The API assembles the markdown from the rows it
// owns and hands it to the Go archiver; the room stays "archiving" until the
// archive_ready message comes back.
const TR_ARCHIVE_NL = String.fromCharCode(10);

export async function archive(input, io) {
  const actor = await io.actor();
  const roomId = String(input.roomId || '');
  const room = await io.fetch('Room', roomId);
  if (!room) return { error: 'NotFound' };
  if (room.ownerId !== actor.id) return { error: 'Forbidden' };
  if (room.phase !== 'open') return { error: 'Conflict' };

  const comments = await io.find('Comment', { where: { roomId }, order: 'createdAt asc', limit: 100 });
  const attachments = await io.find('Attachment', { where: { roomId }, order: 'createdAt asc', limit: 100 });

  const lines = [];
  lines.push('# ' + room.title);
  lines.push('');
  lines.push('Room: /' + room.slug + ' (' + room.id + ')');
  lines.push('Owner: ' + String(room.ownerEmail || ''));
  lines.push('Comments: ' + Number(room.commentCount || 0) + ', attachments: ' + Number(room.attachmentCount || 0));
  lines.push('');
  lines.push('## Comments');
  for (const row of comments.items || []) {
    const text = String(row.text || '').split(TR_ARCHIVE_NL).join(' ');
    lines.push('- ' + row.authorName + ' (' + row.createdAt + '): ' + text.slice(0, 500));
  }
  lines.push('');
  lines.push('## Attachments');
  for (const row of attachments.items || []) {
    lines.push('- ' + row.name + ' (' + Number(row.size || 0) + ' bytes, ' + row.blobKey + ')');
  }
  const markdown = lines.join(TR_ARCHIVE_NL) + TR_ARCHIVE_NL;

  const now = new Date().toISOString();
  await io.update('Room', roomId, { phase: 'archiving', updatedAt: now });
  await io.queuePublish('room_archived', {
    roomId,
    title: room.title,
    markdown,
    ownerEmail: String(room.ownerEmail || ''),
  });
  return { result: { roomId, phase: 'archiving', queued: true } };
}

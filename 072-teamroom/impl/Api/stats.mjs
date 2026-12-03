// Counts come from the schema; online presence is a filtered read because a
// live window is an epoch comparison, not an equality.
export async function stats(input, io) {
  const rooms = await io.count('Room', {});
  const comments = await io.count('Comment', {});
  const attachments = await io.count('Attachment', {});
  const archived = await io.count('Room', { where: { phase: 'archived' } });
  const page = await io.find('Presence', { limit: 1000 });
  const epoch = Math.floor(Date.now() / 1000);
  let online = 0;
  for (const row of page.items || []) {
    if (Number(row.expiresAt) > epoch) online += 1;
  }
  return { result: { rooms, comments, attachments, archived, online } };
}

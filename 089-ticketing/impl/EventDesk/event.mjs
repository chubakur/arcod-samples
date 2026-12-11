// The public show card. No buyer identity is needed to read a hall.
export async function event(input, io) {
  const eventId = String(input.eventId || '');
  const row = await io.fetch('Event', eventId);
  if (!row) return { error: 'NotFound' };
  return { result: row };
}

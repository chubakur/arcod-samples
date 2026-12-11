// The seat map: label and state only, no buyer data.
export async function seats(input, io) {
  const eventId = String(input.eventId || '');
  const page = await io.find('Seat', { where: { eventId }, limit: 100 });
  const items = Array.isArray(page) ? page : ((page && page.items) || []);
  return { result: items };
}

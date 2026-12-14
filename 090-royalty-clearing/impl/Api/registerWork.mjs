// A work is registered once. The writer and publisher shares are basis points
// and must add to 10000; the settler uses them verbatim, so a missing point is
// a bad registration, not a rounding surprise.
const ISRC = /^[A-Z]{2}[A-Z0-9]{3}[0-9]{7}$/;

export async function registerWork(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const roles = Array.isArray(actor.roles) ? actor.roles : [];
  if (!roles.includes('label')) return { error: 'Forbidden' };

  const isrc = String(input.isrc || '').trim().toUpperCase();
  const title = String(input.title || '').trim();
  const writer = String(input.writer || '').trim();
  const writerEmail = String(input.writerEmail || '').trim().toLowerCase();
  const publisher = String(input.publisher || '').trim();
  const publisherEmail = String(input.publisherEmail || '').trim().toLowerCase();
  const writerBps = Number(input.writerBps);
  if (!ISRC.test(isrc)) return { error: 'Invalid' };
  if (title.length < 2 || title.length > 160) return { error: 'Invalid' };
  if (!writer || writer.length > 120 || !publisher || publisher.length > 120) return { error: 'Invalid' };
  if (!writerEmail || !publisherEmail || !writerEmail.includes('@') || !publisherEmail.includes('@')) return { error: 'Invalid' };
  if (!Number.isInteger(writerBps) || writerBps < 0 || writerBps > 10000) return { error: 'Invalid' };

  const found = await io.find('Work', { where: { isrc }, limit: 1 });
  const rows = Array.isArray(found) ? found : ((found && found.items) || []);
  if (rows.length > 0) return { error: 'Conflict' };

  const work = {
    id: await io.new(),
    isrc,
    title,
    writer,
    writerEmail,
    publisher,
    publisherEmail,
    writerBps,
    publisherBps: 10000 - writerBps,
    state: 'active',
    createdAt: new Date().toISOString(),
  };
  await io.insert('Work', work);
  return { result: work };
}

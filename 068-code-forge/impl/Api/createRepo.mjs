// A repository is a slug and an owner. The owner comes from the verified token:
// the address the review letters use is the one the provider asserted, not a
// body field a client could fill with someone else's inbox (issue #94).
export async function createRepo(input, io) {
  const actor = await io.actor();
  const name = String(input.name || '').trim();
  const slug = String(input.slug || '').trim().toLowerCase();
  const ownerEmail = String((actor && actor.email) || '').trim();
  if (!name || name.length > 60) return { error: 'Invalid' };
  if (!/^[a-z0-9][a-z0-9-]{1,39}$/.test(slug)) return { error: 'Invalid' };
  if (!ownerEmail || ownerEmail.indexOf('@') < 1) return { error: 'Unavailable' };

  const existing = await io.find('Repo', { where: { slug }, limit: 1 });
  if ((existing.items || []).length) return { error: 'Conflict' };

  const repo = {
    id: await io.new(),
    ownerId: actor.id,
    ownerEmail,
    name,
    slug,
    createdAt: new Date().toISOString(),
  };
  await io.insert('Repo', repo);
  return { result: repo };
}

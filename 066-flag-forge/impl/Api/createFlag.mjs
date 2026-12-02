// A flag is born with two variants (50/50) so the first publish is already a
// valid weighted split. The key is the public handle and the unique key; the
// salt is fixed for the flag's life, so a subject keeps their bucket when the
// weights change.
const FF_EMAIL = /^[^\s@]+@[^\s@]+\.[^\s@]+$/;
const FF_KEY = /^[a-z][a-z0-9_]{2,40}$/;

export async function createFlag(input, io) {
  const actor = await io.actor();
  const key = String(input.key || '').trim().toLowerCase();
  const name = String(input.name || '').trim();
  const ownerEmail = String(input.ownerEmail || '').trim().toLowerCase();

  if (!FF_KEY.test(key)) return { error: 'Invalid' };
  if (!name || name.length > 120) return { error: 'Invalid' };
  if (!FF_EMAIL.test(ownerEmail) || ownerEmail.length > 160) return { error: 'Invalid' };

  const taken = await io.find('Flag', { where: { key }, limit: 1 });
  if ((taken.items || []).length > 0) return { error: 'Conflict' };

  const id = await io.new();
  const now = new Date().toISOString();
  const salt = id.replace(/-/g, '').slice(0, 16);
  const flag = {
    id,
    key,
    name,
    ownerId: actor.id,
    ownerEmail,
    rollout: 100,
    salt,
    state: 'draft',
    version: 0,
    updatedAt: now,
    createdAt: now,
  };
  await io.insert('Flag', flag);

  const control = {
    id: await io.new(),
    flagId: id,
    name: 'control',
    weight: 50,
    control: true,
    createdAt: now,
  };
  const treatment = {
    id: await io.new(),
    flagId: id,
    name: 'treatment',
    weight: 50,
    control: false,
    createdAt: now,
  };
  await io.insert('Variant', control);
  await io.insert('Variant', treatment);

  return { result: { flag, variants: [control, treatment], rules: [] } };
}

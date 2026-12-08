// A crew member is a row plus a name the roster can print. The code is the
// handle a dispatcher uses, so it is unique and normalised.
export async function registerCrew(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const code = String(input.code || '').trim().toUpperCase();
  const name = String(input.name || '').trim();
  const role = String(input.role || '').trim();
  const base = String(input.base || '').trim().toUpperCase();
  const contact = String(input.contact || '').trim();
  if (!/^[A-Z]{1,2}-[0-9]{2,4}$/.test(code) || name.length < 3 || base.length !== 3) {
    return { error: 'Invalid' };
  }
  if (!['captain', 'firstOfficer', 'cabin'].includes(role)) return { error: 'Invalid' };
  if (!/^[^@\s]+@[^@\s]+\.[A-Za-z]{2,}$/.test(contact)) return { error: 'Invalid' };

  const existing = await io.find('CrewMember', { where: { code }, limit: 1 });
  if (((existing && existing.items) || []).length > 0) return { error: 'Conflict' };

  const id = await io.new();
  const now = new Date().toISOString();
  await io.insert('CrewMember', {
    id,
    code,
    name,
    role,
    base,
    email: contact,
    status: 'active',
    flightMinutes: 0,
    createdAt: now,
    updatedAt: now,
  });
  return { result: { id, code, name, role } };
}

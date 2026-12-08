// The patient is the verified caller: the email comes from the token, not the
// body. A member id is unique, so a second registration is 409.
export async function registerPatient(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const name = String(input.name || '');
  const memberId = String(input.memberId || '');
  const plan = String(input.plan || 'basic');
  const allergies = String(input.allergies || '');
  if (!name || !memberId) return { error: 'Invalid' };

  const found = await io.find('Patient', { where: { memberId }, limit: 1 });
  if (((found && found.items) || []).length > 0) return { error: 'Conflict' };

  const id = await io.new();
  const now = new Date().toISOString();
  await io.insert('Patient', {
    id,
    ownerId: String(actor.id),
    email: String(actor.email || ''),
    name,
    memberId,
    plan,
    allergies,
    createdAt: now,
  });
  return { result: { id, email: String(actor.email || ''), memberId, plan } };
}

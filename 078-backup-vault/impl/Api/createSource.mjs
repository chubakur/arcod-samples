// The owner comes from the token, never from the body. The welcome letter is
// sent to the address Keycloak asserted.
export async function createSource(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const name = String(input.name || '').trim();
  if (!name) return { error: 'Invalid' };
  const description = String(input.description || '').trim();
  const now = new Date().toISOString();
  const id = await io.new();
  const ownerEmail = String(actor.email || '');
  await io.insert('Source', {
    id,
    ownerId: actor.id,
    ownerEmail,
    name,
    description,
    phase: 'active',
    createdAt: now,
  });
  if (ownerEmail) {
    await io.mailSend({
      from: 'vault@backups.test',
      to: ownerEmail,
      subject: 'Backup source created',
      text: 'Source ' + name + ' (' + id + ') is ready.' + String.fromCharCode(10),
    });
  }
  return { result: { id, name, phase: 'active' } };
}

// The position is the order of addition, and the token is minted here so the
// invitation mail can carry a capability the signer uses without an account.
const SEAL_SIGNER_EMAIL = /^[^\s@]+@[^\s@]+\.[^\s@]+$/;
const SEAL_ROLES = ['signer', 'approver', 'witness'];

export async function addSigner(input, io) {
  const actor = await io.actor();
  const envelopeId = String(input.envelopeId || '');
  const name = String(input.name || '').trim();
  const email = String(input.email || '').trim().toLowerCase();
  const role = String(input.role || 'signer').trim().toLowerCase();

  if (!name || name.length > 120) return { error: 'Invalid' };
  if (!SEAL_SIGNER_EMAIL.test(email) || email.length > 160) return { error: 'Invalid' };
  if (!SEAL_ROLES.includes(role)) return { error: 'Invalid' };

  const envelope = await io.fetch('Envelope', envelopeId);
  if (!envelope) return { error: 'NotFound' };
  if (envelope.ownerId !== actor.id) return { error: 'Forbidden' };
  if (envelope.state !== 'draft') return { error: 'Conflict' };

  const count = await io.count('Signer', { where: { envelopeId } });
  if (count >= 5) return { error: 'Conflict' };

  const signer = {
    id: await io.new(),
    envelopeId,
    position: count,
    name,
    email,
    role,
    state: 'waiting',
    token: await io.new(),
    signatureText: '',
    signatureHash: '',
    flags: '',
    signedAt: null,
    createdAt: new Date().toISOString(),
  };
  await io.insert('Signer', signer);
  await io.update('Envelope', envelopeId, { signerCount: count + 1 });

  await io.queuePublish('audit', {
    entryId: await io.new(),
    envelopeId,
    action: 'signer.added',
    actor: actor.id,
    detail: name + ' <' + email + '> position ' + count,
  });
  return { result: signer };
}

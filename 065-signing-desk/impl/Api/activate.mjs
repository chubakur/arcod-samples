// Activation is the only place that decides the first signer and schedules the
// reminder. A second activation is a conflict, not a silent re-send.
function sealInviteBody(envelope, signer) {
  return 'Hello ' + signer.name + ',\n\n'
    + envelope.title + ' is waiting for your signature.\n'
    + 'Open the invitation with this one-time token: ' + signer.token + '\n\n'
    + 'Document SHA-256: ' + envelope.documentSha + '\n'
    + 'You are signer ' + (signer.position + 1) + ' of ' + envelope.signerCount + '.\n';
}

export async function activate(input, io) {
  const actor = await io.actor();
  const envelopeId = String(input.envelopeId || '');
  const envelope = await io.fetch('Envelope', envelopeId);
  if (!envelope) return { error: 'NotFound' };
  if (envelope.ownerId !== actor.id) return { error: 'Forbidden' };
  if (envelope.state !== 'draft') return { error: 'Conflict' };

  const signers = await io.find('Signer', { where: { envelopeId }, order: 'position asc', limit: 10 });
  if (signers.items.length === 0) return { error: 'Invalid' };

  const first = signers.items[0];
  const expiresAt = new Date(Date.now() + 7 * 24 * 3600 * 1000).toISOString();
  const active = await io.update('Envelope', envelopeId, { state: 'active', currentIndex: 0, expiresAt });

  await io.mailSend({
    from: 'desk@signing.test',
    to: first.email,
    subject: 'Signature requested: ' + active.title,
    text: sealInviteBody(active, first),
  });
  await io.queuePublish('audit', {
    entryId: await io.new(),
    envelopeId,
    action: 'envelope.activated',
    actor: actor.id,
    detail: 'first signer ' + first.email,
  });
  await io.queuePublishLater('reminders', { envelopeId, signerId: first.id, position: first.position }, 6);
  return { result: active };
}

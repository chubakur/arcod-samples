// A refusal stops the envelope immediately: later signers must not be asked to
// sign a document that the current signer rejected.
export async function decline(input, io) {
  const token = String(input.token || '');
  const reason = String(input.reason || '').trim();
  if (!token) return { error: 'NotFound' };
  if (!reason || reason.length > 500) return { error: 'Invalid' };

  const found = await io.find('Signer', { where: { token }, limit: 1 });
  const signer = found.items[0];
  if (!signer) return { error: 'NotFound' };

  const envelope = await io.fetch('Envelope', signer.envelopeId);
  if (!envelope) return { error: 'NotFound' };
  if (envelope.state !== 'active') return { error: 'Conflict' };
  if (signer.state !== 'waiting' && signer.state !== 'viewed') return { error: 'Conflict' };
  if (Number(signer.position) !== Number(envelope.currentIndex)) return { error: 'Conflict' };

  await io.update('Signer', signer.id, { state: 'declined', flags: 'declined' });
  const declined = await io.update('Envelope', envelope.id, { state: 'declined' });

  await io.mailSend({
    from: 'desk@signing.test',
    to: envelope.ownerEmail,
    subject: 'Declined: ' + envelope.title,
    text: signer.name + ' <' + signer.email + '> declined to sign.\n\nReason: ' + reason + '\n',
  });
  await io.queuePublish('audit', {
    entryId: await io.new(),
    envelopeId: envelope.id,
    action: 'envelope.declined',
    actor: signer.email,
    detail: reason,
  });
  return { result: declined };
}

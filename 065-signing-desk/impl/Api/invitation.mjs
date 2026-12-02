// The token is the capability: no Keycloak user exists for an external signer.
// The document comes back from S3 so the signer reads exactly the stored bytes.
export async function invitation(input, io) {
  const token = String(input.token || '');
  if (!token) return { error: 'NotFound' };

  const signers = await io.find('Signer', { where: { token }, limit: 1 });
  const signer = signers.items[0];
  if (!signer) return { error: 'NotFound' };

  const envelope = await io.fetch('Envelope', signer.envelopeId);
  if (!envelope) return { error: 'NotFound' };
  if (envelope.state !== 'active') return { error: 'Conflict' };

  if (signer.state === 'waiting') {
    await io.update('Signer', signer.id, { state: 'viewed' });
    signer.state = 'viewed';
    await io.queuePublish('audit', {
      entryId: await io.new(),
      envelopeId: envelope.id,
      action: 'invitation.viewed',
      actor: signer.email,
      detail: 'signer ' + signer.position,
    });
  }

  const bytes = await io.blobGetBytes(envelope.documentKey);
  return {
    result: {
      envelopeId: envelope.id,
      title: envelope.title,
      documentText: Buffer.from(bytes).toString('utf8'),
      signerName: signer.name,
      signerEmail: signer.email,
      role: signer.role,
      position: signer.position,
      signerCount: envelope.signerCount,
      state: signer.state,
      expiresAt: envelope.expiresAt,
    },
  };
}

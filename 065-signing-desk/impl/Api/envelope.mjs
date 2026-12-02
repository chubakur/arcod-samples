// The owner sees the signers and their order. The token is included because the
// owner may need to resend an invitation; a real deployment would return a
// freshly minted link instead.
export async function envelope(input, io) {
  const actor = await io.actor();
  const envelopeId = String(input.envelopeId || '');
  const envelope = await io.fetch('Envelope', envelopeId);
  if (!envelope) return { error: 'NotFound' };
  if (envelope.ownerId !== actor.id) return { error: 'Forbidden' };

  const signers = await io.find('Signer', { where: { envelopeId }, order: 'position asc', limit: 20 });
  return { result: { envelope, signers: signers.items } };
}

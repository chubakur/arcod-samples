// A certificate is a stored artifact, not a rendered view: the bytes the owner
// downloads are the bytes the seal job wrote.
export async function certificate(input, io) {
  const actor = await io.actor();
  const envelopeId = String(input.envelopeId || '');
  const envelope = await io.fetch('Envelope', envelopeId);
  if (!envelope) return { error: 'NotFound' };
  if (envelope.ownerId !== actor.id) return { error: 'Forbidden' };
  if (!envelope.certificateKey) return { error: 'NotFound' };

  const bytes = await io.blobGetBytes(envelope.certificateKey);
  return { result: Buffer.from(bytes) };
}

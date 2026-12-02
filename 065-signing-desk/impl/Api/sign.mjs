// Only the current signer may sign. The hash covers the envelope, the signer,
// the document digest, the signature text and the instant; the Go guard
// recomputes the checksum over the same canonical string.
// sealSha256/sealFnv32 live in createEnvelope.mjs; bodies share one module, so
// the helper is declared once and the guard compares the same checksum.
function sealInvite(envelope, signer) {
  return 'Hello ' + signer.name + ',\n\n'
    + envelope.title + ' now needs your signature.\n'
    + 'One-time token: ' + signer.token + '\n\n'
    + 'Document SHA-256: ' + envelope.documentSha + '\n';
}

export async function sign(input, io) {
  const token = String(input.token || '');
  const signature = String(input.signature || '').trim();
  if (!token) return { error: 'NotFound' };
  if (signature.length < 2 || signature.length > 500) return { error: 'Invalid' };

  const found = await io.find('Signer', { where: { token }, limit: 1 });
  const signer = found.items[0];
  if (!signer) return { error: 'NotFound' };

  const envelope = await io.fetch('Envelope', signer.envelopeId);
  if (!envelope) return { error: 'NotFound' };
  if (envelope.state !== 'active') return { error: 'Conflict' };
  if (signer.state !== 'waiting' && signer.state !== 'viewed') return { error: 'Conflict' };
  if (Number(signer.position) !== Number(envelope.currentIndex)) return { error: 'Conflict' };
  if (envelope.expiresAt && Date.parse(envelope.expiresAt) < Date.now()) return { error: 'Conflict' };

  const signedAt = new Date().toISOString();
  const canonical = [envelope.id, signer.id, envelope.documentSha, signature, signedAt].join('|');
  const signatureHash = sealSha256(canonical);
  const checksum = sealFnv32(canonical);

  const signed = await io.update('Signer', signer.id, {
    state: 'signed',
    signatureText: signature,
    signatureHash,
    signedAt,
  });
  const nextIndex = Number(envelope.currentIndex) + 1;
  await io.update('Envelope', envelope.id, { currentIndex: nextIndex });

  await io.queuePublish('guard', {
    envelopeId: envelope.id,
    signerId: signer.id,
    position: Number(signer.position),
    name: signer.name,
    email: signer.email,
    signatureText: signature,
    signedAt,
    documentSha: envelope.documentSha,
    signatureHash,
    checksum,
    canonical,
    signerCount: Number(envelope.signerCount),
  });
  await io.queuePublish('audit', {
    entryId: await io.new(),
    envelopeId: envelope.id,
    action: 'signer.signed',
    actor: signer.email,
    detail: 'position ' + signer.position + ' hash ' + signatureHash.slice(0, 16),
  });

  const followers = await io.find('Signer', { where: { envelopeId: envelope.id }, order: 'position asc', limit: 10 });
  const next = followers.items.find((row) => Number(row.position) === nextIndex);
  if (next && next.state !== 'signed' && next.state !== 'declined') {
    await io.mailSend({
      from: 'desk@signing.test',
      to: next.email,
      subject: 'Signature requested: ' + envelope.title,
      text: sealInvite(envelope, next),
    });
    await io.queuePublishLater('reminders', { envelopeId: envelope.id, signerId: next.id, position: next.position }, 6);
  }
  return { result: signed };
}

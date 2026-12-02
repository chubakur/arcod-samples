// The seal is the async half of signing: the Go guard's verdict arrives here,
// the signer row is annotated, and only when every signer is signed does the
// edge produce the certificate and mail the participants.
function sealLine(value) {
  return String(value == null ? '' : value);
}

function sealCertificate(envelope, signers, now) {
  const lines = [
    'SIGNING CERTIFICATE',
    '===================',
    'Envelope: ' + envelope.id,
    'Title: ' + envelope.title,
    'Owner: ' + envelope.ownerEmail,
    'Document SHA-256: ' + envelope.documentSha,
    'State: completed',
    'Completed at: ' + now,
    'Signers:',
  ];
  for (const signer of signers) {
    lines.push('  ' + (Number(signer.position) + 1) + '. ' + signer.name + ' <' + signer.email + '> (' + signer.role + ')');
    lines.push('     signed at: ' + sealLine(signer.signedAt));
    lines.push('     signature: ' + sealLine(signer.signatureText));
    lines.push('     hash: ' + sealLine(signer.signatureHash));
  }
  lines.push('');
  lines.push('Produced by signing-desk; the audit chain is in AuditEntry.');
  return lines.join('\n') + '\n';
}

export async function seal(input, io) {
  const envelopeId = String(input.envelopeId || '');
  const signerId = String(input.signerId || '');
  const flags = String(input.flags || '');
  const ok = input.ok === true;

  const signer = await io.fetch('Signer', signerId);
  if (!signer) return { result: { skipped: true } };
  const envelope = await io.fetch('Envelope', envelopeId);
  if (!envelope) return { result: { skipped: true } };

  await io.update('Signer', signerId, { flags: ok ? flags : (flags ? flags : 'guard_rejected') });
  if (envelope.state !== 'active') return { result: { skipped: true } };

  const signers = await io.find('Signer', { where: { envelopeId }, order: 'position asc', limit: 20 });
  const everySigned = signers.items.length > 0 && signers.items.every((row) => row.state === 'signed');
  if (!everySigned) return { result: { sealed: false } };

  const now = new Date().toISOString();
  const certificateKey = 'certificates/' + envelopeId + '.txt';
  const text = sealCertificate(envelope, signers.items, now);
  await io.blobPutBytes(certificateKey, Buffer.from(text, 'utf8'), 'text/plain; charset=utf-8');
  await io.update('Envelope', envelopeId, { state: 'completed', completedAt: now, certificateKey });

  for (const row of signers.items) {
    await io.mailSend({
      from: 'desk@signing.test',
      to: row.email,
      subject: 'Completed: ' + envelope.title,
      text: 'Hello ' + row.name + ',\n\n'
        + envelope.title + ' is fully signed.\n'
        + 'The certificate is stored as ' + certificateKey + '.\n'
        + 'Document SHA-256: ' + envelope.documentSha + '\n',
    });
  }
  await io.queuePublish('audit', {
    entryId: await io.new(),
    envelopeId,
    action: 'envelope.completed',
    actor: envelope.ownerEmail,
    detail: 'certificate ' + certificateKey,
  });
  return { result: { sealed: true, certificateKey } };
}

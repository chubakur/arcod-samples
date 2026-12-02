// The delayed message is only a hint: the job re-reads the signer and sends
// nothing when the envelope moved on or the signer already signed.
export async function remind(input, io) {
  const envelopeId = String(input.envelopeId || '');
  const signerId = String(input.signerId || '');
  const position = Number(input.position);
  const envelope = await io.fetch('Envelope', envelopeId);
  if (!envelope || envelope.state !== 'active') return { result: { skipped: true } };
  const signer = await io.fetch('Signer', signerId);
  if (!signer || signer.state === 'signed' || signer.state === 'declined') return { result: { skipped: true } };
  if (Number(signer.position) !== Number(envelope.currentIndex) || Number(signer.position) !== position) {
    return { result: { skipped: true } };
  }

  await io.mailSend({
    from: 'desk@signing.test',
    to: signer.email,
    subject: 'Reminder: ' + envelope.title,
    text: 'Hello ' + signer.name + ',\n\n'
      + 'This is a reminder that ' + envelope.title + ' is still waiting for your signature.\n'
      + 'One-time token: ' + signer.token + '\n',
  });
  await io.queuePublish('audit', {
    entryId: await io.new(),
    envelopeId,
    action: 'reminder.sent',
    actor: 'system',
    detail: 'signer ' + signer.position,
  });
  return { result: { reminded: true } };
}

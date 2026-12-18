// Python called the insurer and prepared the claim document; the door records
// the verdict and mails the patient with the clinician in cc.
export async function adjudicateClaim(input, io) {
  const claimId = String(input.claimId || '');
  const claimRow = claimId ? await io.fetch('Claim', claimId) : null;
  if (!claimRow) return { result: { ok: false } };
  if (String(claimRow.status) !== 'pending') {
    return { result: { ok: true, skipped: true, status: claimRow.status } };
  }
  const appointmentId = String(input.appointmentId || claimRow.appointmentId);
  const patientId = String(input.patientId || claimRow.patientId);
  const approvedCents = Number(input.approvedCents || 0);
  const patientCents = Number(input.patientCents || 0);
  const claimRef = String(input.claimRef || '');
  const receiptKey = String(input.receiptKey || '');
  const now = new Date().toISOString();

  await io.update('Claim', claimId, {
    status: 'settled',
    approvedCents,
    patientCents,
    claimRef,
    receiptKey,
    submittedAt: now,
    settledAt: now,
  });
  const appointment = await io.fetch('Appointment', appointmentId);
  if (appointment) {
    await io.update('Appointment', appointmentId, { status: 'settled', updatedAt: now });
    if (appointment.patientEmail) {
      const mail = {
        from: 'billing@telehealth.test',
        to: String(appointment.patientEmail),
        subject: 'Claim settled ' + claimRef,
        text: 'Claim ' + claimRef + ' is settled.' + String.fromCharCode(10)
          + 'Approved: ' + approvedCents + ' cents' + String.fromCharCode(10)
          + 'Patient share: ' + patientCents + ' cents' + String.fromCharCode(10)
          + 'Claim document: ' + receiptKey + String.fromCharCode(10),
      };
      if (appointment.clinicianEmail) mail.cc = [String(appointment.clinicianEmail)];
      await io.mailSend(mail);
    }
  }
  await io.publish('session:' + appointmentId, { type: 'claim', status: 'settled', approvedCents });
  return { result: { ok: true, approvedCents, patientCents, claimRef } };
}

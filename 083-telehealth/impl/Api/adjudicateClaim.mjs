// Python prepared the claim document; the door submits it to the insurer and
// closes the claim. The vendor call stays in Node because a non-front service
// does not receive the endpoint URL yet (#131).
export async function adjudicateClaim(input, io) {
  const claimId = String(input.claimId || '');
  const claimRow = await io.fetch('Claim', claimId);
  if (!claimRow) return { result: { ok: false } };
  if (String(claimRow.status) !== 'pending') {
    return { result: { ok: true, skipped: true, status: claimRow.status } };
  }
  const appointmentId = String(input.appointmentId || claimRow.appointmentId);
  const patientId = String(input.patientId || claimRow.patientId);
  const amountCents = Number(input.amountCents || claimRow.amountCents || 0);
  const receiptKey = String(input.receiptKey || '');
  const patient = await io.fetch('Patient', patientId);
  const memberId = patient ? String(patient.memberId) : '';

  let reply = null;
  try {
    reply = await io.remote('Insurer', 'claims', {
      claimId,
      memberId,
      diagnosis: 'J06.9',
      amountCents,
    });
  } catch (err) {
    throw new Error('insurer unreachable: ' + (err && err.message ? err.message : err));
  }
  const httpStatus = Number((reply && reply.status) || 0);
  if (httpStatus < 200 || httpStatus >= 300) throw new Error('insurer answered ' + httpStatus);
  const body = (reply && reply.body) || {};
  const approvedCents = Number(body.approvedCents || 0);
  const patientCents = Number(body.patientCents || 0);
  const claimRef = String(body.claimRef || '');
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
      await io.mailSend({
        from: 'billing@telehealth.test',
        to: String(appointment.patientEmail),
        subject: 'Claim settled ' + claimRef,
        text: 'Claim ' + claimRef + ' is settled.' + String.fromCharCode(10)
          + 'Approved: ' + approvedCents + ' cents' + String.fromCharCode(10)
          + 'Patient share: ' + patientCents + ' cents' + String.fromCharCode(10)
          + 'Claim document: ' + receiptKey + String.fromCharCode(10),
      });
    }
  }
  await io.publish('session:' + appointmentId, { type: 'claim', status: 'settled', approvedCents });
  return { result: { ok: true, approvedCents, patientCents } };
}

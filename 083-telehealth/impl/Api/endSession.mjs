// Ending the visit freezes the notes into S3, opens the claim row and hands
// the request to Python. The claim is settled later, by the queue.
export async function endSession(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const appointmentId = String(input.appointmentId || '');
  const notes = String(input.notes || '');
  const row = await io.fetch('Appointment', appointmentId);
  if (!row) return { error: 'NotFound' };
  const patient = await io.fetch('Patient', String(row.patientId));
  if (!patient || String(patient.ownerId) !== String(actor.id)) return { error: 'Forbidden' };
  if (String(row.status) !== 'live') return { error: 'Invalid' };
  if (!notes) return { error: 'Invalid' };

  const notesKey = 'visits/' + appointmentId + '/notes.txt';
  await io.blobPut(notesKey, notes, 'text/plain; charset=utf-8');

  const claimId = await io.new();
  const now = new Date().toISOString();
  await io.insert('Claim', {
    id: claimId,
    appointmentId,
    patientId: String(row.patientId),
    amountCents: 12000,
    approvedCents: 0,
    patientCents: 0,
    claimRef: '',
    receiptKey: '',
    status: 'pending',
    submittedAt: now,
    settledAt: now,
    createdAt: now,
  });
  await io.update('Appointment', appointmentId, {
    status: 'completed',
    notesKey,
    claimId,
    updatedAt: now,
  });
  await io.queuePublish('claim_requested', {
    claimId,
    appointmentId,
    patientId: String(row.patientId),
    amountCents: 12000,
    diagnosis: 'J06.9',
    notesKey,
    memberId: String(patient.memberId),
  });
  await io.publish('session:' + appointmentId, { type: 'session', status: 'completed', claimId });
  return { result: { id: appointmentId, status: 'completed', copayCents: Number(row.copayCents || 0), roomUrl: String(row.roomUrl || ''), claimId } };
}

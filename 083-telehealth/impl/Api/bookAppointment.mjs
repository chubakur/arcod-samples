// Booking is the door's job: it validates the slot, writes the row and opens
// the asynchronous chain. Eligibility is not decided here.
export async function bookAppointment(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const patientId = String(input.patientId || '');
  const slotAt = String(input.slotAt || '');
  const clinicianEmail = String(input.clinicianEmail || '');
  const reason = String(input.reason || '');
  if (!patientId || !slotAt || !clinicianEmail) return { error: 'Invalid' };

  const patient = await io.fetch('Patient', patientId);
  if (!patient) return { error: 'NotFound' };
  if (String(patient.ownerId) !== String(actor.id)) return { error: 'Forbidden' };

  const parsed = Date.parse(slotAt);
  if (Number.isNaN(parsed) || parsed <= Date.now()) return { error: 'Invalid' };
  const iso = new Date(parsed).toISOString();
  const slotKey = clinicianEmail.toLowerCase() + '|' + iso.slice(0, 16);
  const existing = await io.find('Appointment', { where: { slotKey }, limit: 1 });
  if (((existing && existing.items) || []).length > 0) return { error: 'Conflict' };

  // The insurer is the only synchronous vendor call in the door. It decides
  // whether the visit is covered and what the copay is.
  let reply = null;
  try {
    reply = await io.remote('Insurer', 'eligibility', {
      memberId: String(patient.memberId),
      plan: String(patient.plan),
      reason,
    });
  } catch (err) {
    return { error: 'Unavailable' };
  }
  const httpStatus = Number((reply && reply.status) || 0);
  if (httpStatus < 200 || httpStatus >= 300) return { error: 'Unavailable' };
  const answer = (reply && reply.body) || {};
  const eligible = Number(answer.eligible || 0);
  const copay = Number(answer.copayCents || 0);
  const status = eligible === 1 ? 'covered' : 'denied';

  const id = await io.new();
  const now = new Date().toISOString();
  await io.insert('Appointment', {
    id,
    patientId,
    patientEmail: String(patient.email),
    clinicianEmail,
    slotAt: iso,
    slotKey,
    reason,
    status,
    coverage: String(answer.note || ''),
    copayCents: copay,
    roomUrl: '',
    notesKey: '',
    claimId: '',
    reminderSent: 0,
    createdAt: now,
    updatedAt: now,
  });

  // A short delay in the demo; production would put 24 hours here.
  await io.queuePublishLater('appointment_reminder', { appointmentId: id }, 3);

  await io.mailSend({
    from: 'clinic@telehealth.test',
    to: String(patient.email),
    subject: eligible === 1 ? 'Appointment booked' : 'Appointment booked - coverage denied',
    text: 'Your visit is booked for ' + iso + ' with ' + clinicianEmail + '.'
      + String.fromCharCode(10) + 'Reason: ' + reason
      + String.fromCharCode(10) + 'Coverage: ' + status
      + String.fromCharCode(10) + 'Copay: ' + copay + ' cents' + String.fromCharCode(10),
  });

  return { result: { id, status, copayCents: copay, roomUrl: '', claimId: '' } };
}

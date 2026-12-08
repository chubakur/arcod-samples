// The chain ends here. Go's violations and Python's score decide the outcome:
// a blocked roster is never sent to the crew desk, a clean one is acked and
// mailed to every assigned member. A redelivery after the status moved on is
// a no-op, so a retried job cannot publish twice.
export async function finalize(input, io) {
  const rotationId = String(input.rotationId || '');
  const rotation = await io.fetch('Rotation', rotationId);
  if (!rotation) return { result: { ok: false } };
  if (rotation.status !== 'checked') {
    return { result: { ok: true, skipped: true, status: rotation.status } };
  }

  const slots = await io.find('Assignment', { where: { rotationId }, limit: 50 });
  const assignments = (slots && slots.items) || [];
  const violations = Number(input.violations || rotation.violations || 0);
  const score = Number(input.fatigueScore || 0);
  const now = new Date().toISOString();
  let status = 'published';
  let externalRef = '';
  let note = '';

  if (violations > 0) {
    status = 'blocked';
    note = 'legality: ' + violations + ' violation(s)';
  } else if (score >= 85) {
    status = 'blocked';
    note = 'fatigue score ' + score + ' >= 85';
  } else {
    const crewJson = JSON.stringify(assignments.map((slot) => ({ code: slot.crewCode, role: slot.role })));
    let reply = null;
    try {
      reply = await io.remote('CrewDesk', 'publishRoster', {
        rotationId,
        code: rotation.code,
        crewJson,
      });
    } catch (err) {
      throw new Error('crew desk unreachable: ' + (err && err.message ? err.message : err));
    }
    const httpStatus = Number((reply && reply.status) || 200);
    if (httpStatus >= 500) throw new Error('crew desk answered ' + httpStatus);
    const body = reply && reply.body ? reply.body : reply;
    if (httpStatus >= 400) {
      status = 'blocked';
      note = 'crew desk refused the roster';
    } else {
      externalRef = String((body && body.ack) || '');
    }
  }

  await io.update('Rotation', rotationId, {
    status,
    externalRef,
    note,
    fatigueScore: score,
    updatedAt: now,
  });

  for (const slot of assignments) {
    const crew = await io.fetch('CrewMember', slot.crewId);
    if (!crew || !crew.email) continue;
    await io.mailSend({
      from: 'crew-control@skyline-air.test',
      to: String(crew.email),
      subject: status === 'published'
        ? 'Roster ' + rotation.code + ' published'
        : 'Roster ' + rotation.code + ' blocked',
      text: 'Rotation ' + rotation.code + ' at ' + rotation.base + String.fromCharCode(10)
        + 'Status: ' + status + String.fromCharCode(10)
        + 'Fatigue score: ' + score + String.fromCharCode(10)
        + (note ? note + String.fromCharCode(10) : '')
        + 'Report: reports/' + rotationId + '.csv' + String.fromCharCode(10),
    });
  }

  if (status === 'blocked') {
    await io.mailSend({
      from: 'crew-control@skyline-air.test',
      to: 'ops@skyline-air.test',
      subject: 'Roster ' + rotation.code + ' blocked',
      text: 'Rotation ' + rotation.code + ' needs a dispatcher.' + String.fromCharCode(10)
        + 'Violations: ' + violations + String.fromCharCode(10)
        + 'Fatigue score: ' + score + String.fromCharCode(10),
    });
  }
  return { result: { ok: true, status, violations, fatigueScore: score } };
}

export async function applyCapacity(input, io) {
  const applicationId = String(input.applicationId || '');
  const feasible = Number(input.feasible || 0);
  const headroomMw = Number(input.headroomMw || 0);
  const constraints = String(input.constraints || '');
  if (!applicationId) return { ok: false, reason: 'missing_input' };
  const row = await io.fetch('Application', applicationId);
  if (!row) return { ok: false, reason: 'application_missing' };
  if (String(row.state) !== 'queued') return { ok: true, skipped: true };
  const now = new Date().toISOString();
  if (feasible === 1) {
    await io.update('Application', applicationId, {
      state: 'capacity_ok',
      capacityFeasible: true,
      headroomMw,
      constraints,
      updatedAt: now,
    });
    return { ok: true, state: 'capacity_ok', applicationId };
  }
  await io.update('Application', applicationId, {
    state: 'rejected',
    capacityFeasible: false,
    headroomMw,
    constraints,
    updatedAt: now,
  });
  try {
    await io.mailSend({
      from: 'grid@operator.test',
      to: String(row.applicantEmail || '').toLowerCase(),
      subject: 'Interconnection application rejected',
      text: 'Your application ' + applicationId + ' for feeder ' + String(row.feederCode)
        + ' was rejected by the capacity check.' + String.fromCharCode(10)
        + 'Available headroom: ' + headroomMw + ' MW.' + String.fromCharCode(10)
        + 'Constraints: ' + constraints + String.fromCharCode(10),
    });
  } catch (err) {
    await io.update('Application', applicationId, { state: 'queued', updatedAt: now });
    throw err;
  }
  return { ok: true, state: 'rejected', applicationId };
}

function applicationReadView(row) {
  return {
    id: String(row.id),
    applicantEmail: String(row.applicantEmail),
    applicantName: String(row.applicantName),
    feederId: String(row.feederId),
    feederCode: String(row.feederCode),
    substation: String(row.substation),
    technology: String(row.technology),
    capacityMw: Number(row.capacityMw || 0),
    state: String(row.state),
    capacityFeasible: Boolean(row.capacityFeasible),
    headroomMw: Number(row.headroomMw || 0),
    constraints: String(row.constraints || ''),
    studyId: String(row.studyId || ''),
    allocatedCostCents: Number(row.allocatedCostCents || 0),
    isoRef: String(row.isoRef || ''),
    createdAt: String(row.createdAt),
    updatedAt: String(row.updatedAt),
  };
}

export async function application(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const roles = Array.isArray(actor.roles) ? actor.roles : [];
  const roleOk = roles.includes('applicant') || roles.includes('engineer') || roles.includes('regulator');
  if (!roleOk) return { error: 'Forbidden' };
  const applicationId = String(input.applicationId || '');
  const row = await io.fetch('Application', applicationId);
  if (!row) return { error: 'NotFound' };
  const privileged = roles.includes('engineer') || roles.includes('regulator');
  if (!privileged) {
    const email = String(actor.email || '').trim().toLowerCase();
    if (String(row.applicantEmail).toLowerCase() !== email) return { error: 'Forbidden' };
  }
  return { result: applicationReadView(row) };
}

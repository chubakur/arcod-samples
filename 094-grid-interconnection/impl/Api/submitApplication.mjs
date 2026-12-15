const submitTechnology = ['solar', 'wind', 'storage', 'gas'];
const submitActiveStates = ['queued', 'capacity_ok', 'studying', 'approved'];

function submitApplicationView(row) {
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

function submitRowsOf(found) {
  return Array.isArray(found) ? found : ((found && found.items) || []);
}

export async function submitApplication(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const roles = Array.isArray(actor.roles) ? actor.roles : [];
  if (!roles.includes('applicant')) return { error: 'Forbidden' };
  const email = String(actor.email || '').trim().toLowerCase();
  const feederId = String(input.feederId || '');
  const feeder = await io.fetch('Feeder', feederId);
  if (!feeder) return { error: 'NotFound' };
  if (String(feeder.state) !== 'active') return { error: 'Conflict' };
  const applicantName = String(input.applicantName || '').trim();
  const technology = String(input.technology || '').trim().toLowerCase();
  const capacityMw = Number(input.capacityMw);
  if (!applicantName || applicantName.length > 100) return { error: 'Invalid' };
  if (!submitTechnology.includes(technology)) return { error: 'Invalid' };
  if (!Number.isInteger(capacityMw) || capacityMw <= 0 || capacityMw > 500) return { error: 'Invalid' };

  const peers = submitRowsOf(await io.find('Application', { where: { feederId }, limit: 200 }));
  let existingMw = 0;
  for (const row of peers) {
    if (submitActiveStates.includes(String(row.state))) {
      existingMw += Number(row.capacityMw || 0);
    }
  }
  const now = new Date().toISOString();
  const applicationId = await io.new();
  const snapshot = {
    applicationId,
    feederId,
    feederCode: String(feeder.code),
    substation: String(feeder.substation),
    voltageKv: Number(feeder.voltageKv || 0),
    feederCapacityMw: Number(feeder.capacityMw || 0),
    feederLoadMw: Number(feeder.loadMw || 0),
    existingMw,
    requestedMw: capacityMw,
    technology,
    requestedAt: now,
  };
  const gridKey = 'grid/' + applicationId + '.json';
  await io.blobPut(gridKey, JSON.stringify(snapshot), 'application/json');
  const application = {
    id: applicationId,
    applicantEmail: email,
    applicantName,
    feederId,
    feederCode: String(feeder.code),
    substation: String(feeder.substation),
    technology,
    capacityMw,
    state: 'queued',
    capacityFeasible: false,
    headroomMw: 0,
    constraints: '',
    studyId: '',
    allocatedCostCents: 0,
    isoRef: '',
    createdAt: now,
    updatedAt: now,
  };
  await io.insert('Application', application);
  await io.queuePublish('application_queued', {
    applicationId,
    gridKey,
    feederId,
    requestedAt: now,
  });
  return { result: submitApplicationView(application) };
}

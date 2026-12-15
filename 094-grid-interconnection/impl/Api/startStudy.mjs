function startStudyView(row) {
  return {
    id: String(row.id),
    substation: String(row.substation),
    state: String(row.state),
    members: Number(row.members || 0),
    totalMw: Number(row.totalMw || 0),
    upgradeCostCents: Number(row.upgradeCostCents || 0),
    isoRef: String(row.isoRef || ''),
    createdAt: String(row.createdAt),
    updatedAt: String(row.updatedAt),
  };
}

function startStudyRowsOf(found) {
  return Array.isArray(found) ? found : ((found && found.items) || []);
}

export async function startStudy(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const roles = Array.isArray(actor.roles) ? actor.roles : [];
  if (!roles.includes('engineer')) return { error: 'Forbidden' };
  const substation = String(input.substation || '').trim();
  if (!substation) return { error: 'Invalid' };
  const eligible = startStudyRowsOf(await io.find('Application', {
    where: { substation, state: 'capacity_ok' },
    limit: 200,
  }));
  if (eligible.length === 0) return { error: 'Invalid' };
  const now = new Date().toISOString();
  const studyId = await io.new();
  let totalMw = 0;
  const members = [];
  for (const row of eligible) {
    const mw = Number(row.capacityMw || 0);
    totalMw += mw;
    members.push({
      applicationId: String(row.id),
      applicantEmail: String(row.applicantEmail),
      applicantName: String(row.applicantName),
      technology: String(row.technology),
      capacityMw: mw,
    });
  }
  const clusterKey = 'studies/' + studyId + '/cluster.json';
  const snapshot = { studyId, substation, members };
  await io.blobPut(clusterKey, JSON.stringify(snapshot), 'application/json');
  const study = {
    id: studyId,
    substation,
    state: 'collecting',
    members: members.length,
    totalMw,
    upgradeCostCents: 0,
    isoRef: '',
    createdAt: now,
    updatedAt: now,
  };
  await io.insert('Study', study);
  for (const row of eligible) {
    await io.update('Application', String(row.id), {
      studyId,
      state: 'studying',
      updatedAt: now,
    });
  }
  await io.queuePublish('cluster_ready', {
    studyId,
    substation,
    clusterKey,
  });
  return { result: startStudyView(study) };
}

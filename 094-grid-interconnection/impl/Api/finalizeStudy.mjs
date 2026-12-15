function finalizeRowsOf(found) {
  return Array.isArray(found) ? found : ((found && found.items) || []);
}

export async function finalizeStudy(input, io) {
  const studyId = String(input.studyId || '');
  const resultKey = String(input.resultKey || '');
  if (!studyId || !resultKey) return { ok: false, reason: 'missing_input' };
  const study = await io.fetch('Study', studyId);
  if (!study) return { ok: false, reason: 'study_missing' };
  if (String(study.state) === 'approved') return { ok: true, skipped: true };
  let result;
  try {
    result = JSON.parse(String(await io.blobGet(resultKey)));
  } catch (err) {
    return { ok: false, reason: 'result_invalid' };
  }
  const totalMw = Number(result.totalMw || 0);
  const upgradeCostCents = Number(result.upgradeCostCents || 0);
  const members = Number(result.members || 0);
  const allocations = Array.isArray(result.allocations) ? result.allocations : [];
  if (allocations.length === 0) return { ok: false, reason: 'allocations_empty' };

  const now = new Date().toISOString();
  let isoRef = String(study.isoRef || '');
  if (!isoRef) {
    const reply = await io.remote('ISO', 'approve', {
      studyId,
      substation: String(study.substation),
      totalMw,
      upgradeCostCents,
    });
    const status = Number((reply || {}).status || 0);
    const body = (reply && reply.body) || {};
    if (status < 200 || status >= 300 || !body.approved || !body.reference) {
      throw new Error('ISO rejected or failed: status ' + status + ' ' + String(body.reason || ''));
    }
    isoRef = String(body.reference);
    await io.update('Study', studyId, {
      state: 'finalizing',
      isoRef,
      totalMw,
      upgradeCostCents,
      updatedAt: now,
    });
  }

  const rows = finalizeRowsOf(await io.find('Application', { where: { studyId }, limit: 200 }));
  const byId = new Map();
  for (const row of rows) byId.set(String(row.id), row);
  for (const allocation of allocations) {
    const applicationId = String(allocation.applicationId || '');
    const row = byId.get(applicationId);
    if (!row) continue;
    if (String(row.state) === 'approved') continue;
    const allocated = Number(allocation.allocatedCostCents || 0);
    await io.update('Application', applicationId, {
      state: 'approved',
      allocatedCostCents: allocated,
      isoRef,
      updatedAt: now,
    });
    await io.mailSend({
      from: 'grid@operator.test',
      to: String(row.applicantEmail || '').toLowerCase(),
      subject: 'Interconnection approved',
      text: 'Your interconnection application ' + applicationId + ' (' + String(row.capacityMw)
        + ' MW ' + String(row.technology) + ') is approved.' + String.fromCharCode(10)
        + 'Study: ' + studyId + ', substation ' + String(study.substation) + String.fromCharCode(10)
        + 'Network upgrade cost allocated to you: ' + (allocated / 100).toFixed(2) + ' EUR.' + String.fromCharCode(10)
        + 'ISO reference: ' + isoRef + String.fromCharCode(10),
    });
  }
  await io.olapAppend('GridMetric', {
    id: studyId,
    studyId,
    substation: String(study.substation),
    members,
    totalMw,
    upgradeCostCents,
    approved: true,
    at: now,
  }, { idempotencyKey: 'grid-study:' + studyId });
  await io.update('Study', studyId, {
    state: 'approved',
    members,
    totalMw,
    upgradeCostCents,
    isoRef,
    updatedAt: now,
  });
  return { ok: true, status: 'approved', studyId, isoRef, upgradeCostCents, members };
}

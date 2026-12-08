// Publication freezes the roster into one S3 snapshot that Go can audit
// without a second query, then hands the rotation to the queue. The claim
// stops two dispatchers from starting the same pass twice.
export async function publishRotation(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const rotationId = String(input.rotationId || '');
  const rotation = await io.fetch('Rotation', rotationId);
  if (!rotation) return { error: 'NotFound' };
  if (rotation.status !== 'draft') return { error: 'Conflict' };

  const found = await io.find('Assignment', { where: { rotationId }, limit: 50 });
  const assignments = (found && found.items) || [];
  if (assignments.length === 0) return { error: 'Conflict' };

  const won = await io.claim('publish:' + rotationId, 120);
  if (!won) return { error: 'Conflict' };

  // Dates come back from SQL as whatever the driver spells; Go compares the
  // ISO strings lexicographically, so normalise them once here.
  const iso = (value) => {
    const parsed = Date.parse(String(value || ''));
    return Number.isNaN(parsed) ? String(value || '') : new Date(parsed).toISOString();
  };

  const roster = [];
  for (const slot of assignments) {
    const crew = await io.fetch('CrewMember', slot.crewId);
    const quals = await io.find('Qualification', { where: { crewId: slot.crewId }, limit: 20 });
    roster.push({
      crewId: slot.crewId,
      crewCode: slot.crewCode,
      name: crew ? String(crew.name) : '',
      role: String(slot.role),
      dutyMinutes: Number(slot.dutyMinutes || 0),
      qualifications: ((quals && quals.items) || []).map((q) => ({
        kind: String(q.kind),
        rating: String(q.rating),
        validUntil: iso(q.validUntil),
      })),
    });
  }

  const inputKey = 'checks/' + rotationId + '/input.json';
  const legsKey = 'pairings/' + rotationId + '.json';
  const now = new Date().toISOString();
  const note = String(input.note || '');
  await io.blobPut(inputKey, JSON.stringify({
    rotationId,
    code: rotation.code,
    base: rotation.base,
    startsAt: iso(rotation.startsAt),
    reportAt: iso(rotation.reportAt),
    releaseAt: iso(rotation.releaseAt),
    dutyMinutes: Number(rotation.dutyMinutes || 0),
    minCrew: Number(rotation.minCrew || 0),
    assignments: roster,
  }), 'application/json');

  await io.update('Rotation', rotationId, { status: 'validating', note, updatedAt: now });
  await io.queuePublish('rotation_validate', { rotationId, inputKey, legsKey, requestedAt: now });
  return { result: { id: rotationId, code: rotation.code, status: 'validating', legs: Number(rotation.legs) } };
}

// Admin retires an artwork from lending. Existing loans are unaffected; new
// requests for it answer 409 Conflict. The snapshot is refreshed so consumers
// see available:false.
export async function retireArtifact(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const roles = Array.isArray(actor.roles) ? actor.roles : [];
  if (!roles.includes('admin')) return { error: 'Forbidden' };
  const artifactId = String(input.artifactId || '').trim();
  if (!artifactId) return { error: 'Invalid' };
  const row = await io.fetch('Artifact', artifactId);
  if (!row) return { error: 'NotFound' };
  if (row.available === false) return { error: 'Conflict' };
  const now = new Date().toISOString();
  const updated = await io.updateWhere('Artifact', { id: artifactId, available: true }, { available: false, updatedAt: now });
  if (!updated || Number(updated.updated) <= 0) return { error: 'Conflict' };
  const next = { ...row, available: false, updatedAt: now };
  await io.blobPut('artifacts/' + String(row.code || '') + '.json', JSON.stringify({
    code: row.code,
    title: row.title,
    artist: row.artist,
    valueCents: row.valueCents,
    fragile: row.fragile,
    requiresClimate: row.requiresClimate,
    minTempC: row.minTempC,
    maxTempC: row.maxTempC,
    available: false,
    updatedAt: now,
  }), 'application/json');
  return { result: next };
}

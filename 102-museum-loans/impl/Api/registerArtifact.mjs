// Admin catalogs an artwork. The snapshot in artifacts/<code>.json is read by
// the Go Conservator and the Python Actuary (value for coverage).
function raRows(found) {
  return Array.isArray(found) ? found : ((found && found.items) || []);
}

export async function registerArtifact(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const roles = Array.isArray(actor.roles) ? actor.roles : [];
  if (!roles.includes('admin')) return { error: 'Forbidden' };
  const code = String(input.code || '').trim().toUpperCase();
  const title = String(input.title || '').trim();
  const artist = String(input.artist || '').trim();
  const valueCents = Number(input.valueCents);
  const fragile = input.fragile === true;
  const requiresClimate = input.requiresClimate === true;
  const minTempC = Number(input.minTempC);
  const maxTempC = Number(input.maxTempC);
  if (!/^ART-[0-9]{3}$/.test(code)) return { error: 'Invalid' };
  if (title.length < 2 || title.length > 120) return { error: 'Invalid' };
  if (artist.length < 1 || artist.length > 80) return { error: 'Invalid' };
  if (!Number.isInteger(valueCents) || valueCents < 1000 || valueCents > 100000000000) return { error: 'Invalid' };
  if (!Number.isInteger(minTempC) || minTempC < -30 || minTempC > 60) return { error: 'Invalid' };
  if (!Number.isInteger(maxTempC) || maxTempC < -30 || maxTempC > 60 || maxTempC <= minTempC) return { error: 'Invalid' };
  const duplicate = raRows(await io.find('Artifact', { where: { code }, limit: 1 }));
  if (duplicate.length > 0) return { error: 'Conflict' };
  const id = await io.new();
  const now = new Date().toISOString();
  const row = {
    id,
    code,
    title,
    artist,
    valueCents,
    fragile,
    requiresClimate,
    minTempC,
    maxTempC,
    available: true,
    loans: 0,
    insuredCents: 0,
    createdAt: now,
    updatedAt: now,
  };
  await io.insert('Artifact', row);
  await io.blobPut('artifacts/' + code + '.json', JSON.stringify({
    code,
    title,
    artist,
    valueCents,
    fragile,
    requiresClimate,
    minTempC,
    maxTempC,
    available: true,
    updatedAt: now,
  }), 'application/json');
  return { result: row };
}

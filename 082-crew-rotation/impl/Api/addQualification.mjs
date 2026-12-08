// A rating or a medical is a dated row. The Go auditor compares the date with
// the rotation start, so an expired row is not deleted: it is evidence.
export async function addQualification(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const crewId = String(input.crewId || '');
  const crew = await io.fetch('CrewMember', crewId);
  if (!crew) return { error: 'NotFound' };
  const kind = String(input.kind || '').trim();
  const rating = String(input.rating || '').trim().toUpperCase();
  const issuer = String(input.issuer || 'CAA').trim();
  const validUntil = String(input.validUntil || '').trim();
  if (!['typeRating', 'medical', 'cabin'].includes(kind)) return { error: 'Invalid' };
  if (!rating || !/^\d{4}-\d{2}-\d{2}/.test(validUntil)) return { error: 'Invalid' };
  if (Number.isNaN(Date.parse(validUntil))) return { error: 'Invalid' };

  const id = await io.new();
  const now = new Date().toISOString();
  await io.insert('Qualification', {
    id,
    crewId,
    kind,
    rating,
    validUntil: new Date(validUntil).toISOString(),
    issuer,
    createdAt: now,
  });
  return {
    result: { id, crewId, kind, rating, validUntil: new Date(validUntil).toISOString(), issuer, createdAt: now },
  };
}

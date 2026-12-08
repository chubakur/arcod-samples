// The pairing is the crew desk's data: the door asks over HTTP, keeps the legs
// in S3 and only the counts in SQL. reportAt is 50 minutes before the first
// departure, releaseAt 30 minutes after the last arrival — one duty period.
export async function createRotation(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const code = String(input.code || '').trim().toUpperCase();
  const base = String(input.base || '').trim().toUpperCase();
  const day = String(input.day || '').trim();
  const fleet = String(input.fleet || 'A320').trim().toUpperCase();
  const minCrew = Number(input.minCrew || 2);
  if (!/^ROT-[0-9]{3,6}$/.test(code) || base.length !== 3) return { error: 'Invalid' };
  if (!/^\d{4}-\d{2}-\d{2}$/.test(day)) return { error: 'Invalid' };
  if (!Number.isInteger(minCrew) || minCrew < 1 || minCrew > 6) return { error: 'Invalid' };

  const existing = await io.find('Rotation', { where: { code }, limit: 1 });
  if (((existing && existing.items) || []).length > 0) return { error: 'Conflict' };

  let reply = null;
  try {
    reply = await io.remote('CrewDesk', 'pairing', { base, date: day });
  } catch (err) {
    return { error: 'Unavailable' };
  }
  const httpStatus = Number((reply && reply.status) || 200);
  if (httpStatus >= 500) return { error: 'Unavailable' };
  if (httpStatus >= 400) return { error: 'Invalid' };

  const body = reply && reply.body ? reply.body : reply;
  let legs = [];
  try {
    legs = JSON.parse(String((body && body.legsJson) || '[]'));
  } catch (err) {
    return { error: 'Invalid' };
  }
  if (!Array.isArray(legs) || legs.length === 0) return { error: 'Invalid' };

  const ordered = legs
    .map((leg) => ({
      flightNo: String(leg.flightNo || ''),
      from: String(leg.from || ''),
      to: String(leg.to || ''),
      depAt: String(leg.depAt || ''),
      arrAt: String(leg.arrAt || ''),
      blockMinutes: Number(leg.blockMinutes || 0),
    }))
    .sort((a, b) => Date.parse(a.depAt) - Date.parse(b.depAt));

  const first = Date.parse(ordered[0].depAt);
  const last = Date.parse(ordered[ordered.length - 1].arrAt);
  if (Number.isNaN(first) || Number.isNaN(last)) return { error: 'Invalid' };
  const reportAt = new Date(first - 50 * 60000).toISOString();
  const releaseAt = new Date(last + 30 * 60000).toISOString();
  const blockMinutes = ordered.reduce((sum, leg) => sum + leg.blockMinutes, 0);
  const dutyMinutes = Math.round((last + 30 * 60000 - (first - 50 * 60000)) / 60000);

  const id = await io.new();
  const now = new Date().toISOString();
  await io.insert('Rotation', {
    id,
    code,
    base,
    fleet,
    day,
    startsAt: reportAt,
    endsAt: releaseAt,
    reportAt,
    releaseAt,
    legs: ordered.length,
    blockMinutes,
    dutyMinutes,
    minCrew,
    fatigueScore: 0,
    violations: 0,
    status: 'draft',
    externalRef: String((body && body.pairingId) || ''),
    note: '',
    createdAt: now,
    updatedAt: now,
  });
  await io.blobPut('pairings/' + id + '.json', JSON.stringify(ordered), 'application/json');
  return { result: { id, code, status: 'draft', legs: ordered.length } };
}

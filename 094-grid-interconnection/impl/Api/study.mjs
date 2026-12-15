function studyReadView(row) {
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

export async function study(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const roles = Array.isArray(actor.roles) ? actor.roles : [];
  if (!roles.includes('engineer') && !roles.includes('regulator')) return { error: 'Forbidden' };
  const studyId = String(input.studyId || '');
  const row = await io.fetch('Study', studyId);
  if (!row) return { error: 'NotFound' };
  return { result: studyReadView(row) };
}

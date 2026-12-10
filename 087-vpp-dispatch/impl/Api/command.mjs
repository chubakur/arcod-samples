export async function command(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const row = await io.fetch('Command', String(input.commandId || ''));
  if (!row) return { error: 'NotFound' };
  return {
    result: {
      id: String(row.id),
      siteId: String(row.siteId),
      targetKw: Number(row.targetKw || 0),
      minutes: Number(row.minutes || 0),
      phase: String(row.phase || ''),
      note: String(row.note || ''),
      createdAt: String(row.createdAt || ''),
      ackedAt: row.ackedAt ? String(row.ackedAt) : null,
    },
  };
}

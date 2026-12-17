// Writes the granted slot schedule CSV to S3 and freezes the season.
export async function publishSeason(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const roles = Array.isArray(actor.roles) ? actor.roles : [];
  if (!roles.includes('coordinator') && !roles.includes('admin')) return { error: 'Forbidden' };
  const seasonId = String(input.seasonId || '').trim();
  if (!seasonId) return { error: 'Invalid' };
  const season = await io.fetch('Season', seasonId);
  if (!season) return { error: 'NotFound' };
  if (String(season.state || '') !== 'open') return { error: 'Conflict' };
  const found = await io.find('Allocation', { where: { seasonId }, limit: 500 });
  const rows = (Array.isArray(found) ? found : ((found && found.items) || []))
    .filter((row) => Number(row.grantedSlots || 0) > 0)
    .sort((a, b) => String(a.flightNumber || '').localeCompare(String(b.flightNumber || '')));
  const lines = ['seasonId,airportCode,airlineCode,flightNumber,hour,requestedSlots,grantedSlots,allocationStatus,priority,runway,slotCode,chargeCents,priorityScore'];
  for (const row of rows) {
    lines.push([
      row.seasonId, row.airportCode, row.airlineCode, row.flightNumber, row.hour,
      row.requestedSlots, row.grantedSlots, row.allocationStatus, row.priority,
      row.runway, row.slotCode, row.chargeCents, row.priorityScore,
    ].join(','));
  }
  const csvKey = 'schedules/' + seasonId + '.csv';
  await io.blobPut(csvKey, lines.join('\n') + '\n', 'text/csv');
  const now = new Date().toISOString();
  const updated = await io.updateWhere('Season', { id: seasonId, state: 'open' }, {
    state: 'published',
    updatedAt: now,
  });
  if (!updated || Number(updated.updated) <= 0) return { error: 'Conflict' };
  const fresh = await io.fetch('Season', seasonId);
  return { result: fresh };
}

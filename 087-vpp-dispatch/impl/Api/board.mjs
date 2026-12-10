// The operator board: SQL counts plus the Wh Go appended to ClickHouse.
export async function board(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const sites = await io.count('Site', { where: {} });
  const openWindows = await io.count('Window', { where: { state: 'open' } });
  const settled = await io.count('Settlement', { where: { state: 'ready' } });
  const issuedCommands = await io.count('Command', { where: { phase: 'issued' } });
  const rows = await io.olapSelect('TelemetryHour', {
    where: {},
    metrics: [{ name: 'wh', op: 'sum', field: 'wh' }],
  });
  const meteredWh = Number(((rows || [])[0] || {}).wh || 0);
  return { result: { sites, openWindows, settled, issuedCommands, meteredWh } };
}

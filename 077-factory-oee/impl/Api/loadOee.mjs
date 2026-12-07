// One OLAP row per completed run. appendMany is still missing from makeIo
// (#109), so the batch is a loop of single appends; the rollup is correct and
// the round-trip cost is the documented gap.
export async function loadOee(input, io) {
  const period = String(input.period || '').trim();
  let cursor = null;
  let appended = 0;
  // A keyset page, not the first 200 rows: a factory with a year of runs must
  // not silently lose the tail of its rollup.
  do {
    const page = await io.find('Run', { where: { phase: 'completed' }, limit: 200, cursor });
    const runs = page.items || [];
    for (const run of runs) {
      const runPeriod = String(run.startedAt || '').slice(0, 7);
      if (period && runPeriod !== period) continue;
      if (run.oeeLoaded) continue;
      const machine = await io.fetch('Machine', run.machineId);
      const planned = Math.max(1, Number(run.plannedSeconds || 0));
      const downtime = Math.max(0, Number(run.downtimeSeconds || 0));
      const good = Math.max(0, Number(run.goodQty || 0));
      const scrap = Math.max(0, Number(run.scrapQty || 0));
      const runSeconds = Math.max(1, planned - downtime);
      const availability = Math.min(1, runSeconds / planned);
      const idealSeconds = machine ? Number(machine.idealCycleMs || 0) / 1000 : 0;
      const performance = idealSeconds > 0
        ? Math.min(1, ((good + scrap) * idealSeconds) / runSeconds)
        : 1;
      const quality = good + scrap > 0 ? good / (good + scrap) : 0;
      const oeeBps = Math.round(availability * performance * quality * 10000);
      await io.olapAppend('OeeEvent', {
        runId: String(run.id),
        machineId: String(run.machineId),
        period: runPeriod || period,
        goodQty: good,
        scrapQty: scrap,
        plannedSeconds: planned,
        downtimeSeconds: downtime,
        oeeBps,
        occurredAt: String(run.startedAt),
      });
      await io.update('Run', String(run.id), { oeeLoaded: true, updatedAt: new Date().toISOString() });
      appended += 1;
    }
    cursor = page.next || null;
  } while (cursor);
  return { result: { appended, period } };
}

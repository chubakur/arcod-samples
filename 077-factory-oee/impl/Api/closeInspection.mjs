// The Python consumer scored the samples; this job stores the verdict and
// alerts quality when the process is not capable.
export async function closeInspection(input, io) {
  const inspectionId = String(input.inspectionId || '');
  if (!inspectionId) return { result: { updated: false } };
  const row = await io.fetch('Inspection', inspectionId);
  if (!row) return { result: { updated: false } };
  if (row.phase === 'scored') return { result: { updated: false, duplicated: true } };

  const mean = Number(input.mean || 0);
  const stdev = Number(input.stdev || 0);
  const cp = Number(input.cp || 0);
  const cpk = Number(input.cpk || 0);
  const verdict = String(input.verdict || 'marginal');
  const reportKey = String(input.reportKey || '');
  const now = new Date().toISOString();
  await io.update('Inspection', inspectionId, {
    mean,
    stdev,
    cp,
    cpk,
    verdict,
    reportKey,
    phase: 'scored',
    updatedAt: now,
  });

  if (verdict !== 'capable') {
    await io.mailSend({
      from: 'mes@factory.test',
      to: 'quality@factory.test',
      subject: 'Inspection ' + inspectionId + ' is ' + verdict,
      text: 'Inspection: ' + inspectionId + String.fromCharCode(10)
        + 'Run: ' + String(row.runId || '') + String.fromCharCode(10)
        + 'Cp: ' + cp.toFixed(3) + ', Cpk: ' + cpk.toFixed(3) + String.fromCharCode(10)
        + 'Report: ' + reportKey + String.fromCharCode(10),
    });
  }
  return { result: { updated: true, verdict } };
}

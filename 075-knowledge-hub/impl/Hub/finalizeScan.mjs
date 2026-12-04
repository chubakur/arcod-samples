export async function finalizeScan(input, io) {
  const documentId = String(input.documentId || '');
  const spaceId = String(input.spaceId || '');
  const verdict = String(input.verdict || 'clean');
  const risk = Number(input.risk || 0);
  const findings = String(input.findings || '');
  const reportKey = String(input.reportKey || '');
  if (!documentId) return { result: { updated: false } };

  const row = await io.fetch('Document', documentId);
  if (!row) return { result: { updated: false } };
  await io.update('Document', documentId, {
    scanPhase: verdict,
    scanRisk: risk,
    scanFindings: findings,
    scanKey: reportKey,
  });

  if (verdict === 'flagged') {
    const space = await io.fetch('Space', spaceId);
    if (space && space.ownerEmail) {
      await io.mailSend({
        from: 'hub@knowledge.test',
        to: String(space.ownerEmail),
        subject: 'Document flagged: ' + row.title,
        text: 'Document ' + documentId + ' was flagged by the content guard.' + String.fromCharCode(10)
          + 'Risk: ' + risk + '/100' + String.fromCharCode(10)
          + 'Findings: ' + findings + String.fromCharCode(10)
          + 'Report: ' + reportKey + String.fromCharCode(10),
      });
    }
  }
  return { result: { updated: true, verdict, risk } };
}

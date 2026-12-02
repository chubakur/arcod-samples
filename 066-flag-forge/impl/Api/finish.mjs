// The conclusion job: the Python service computes the z-test, this job writes
// the artifact, flips the row and mails the owner. A repeated message sees
// "concluded" and returns without a second letter.
export async function finish(input, io) {
  const experimentId = String(input.experimentId || '');
  const row = await io.fetch('Experiment', experimentId);
  if (!row) return { result: { skipped: true } };
  if (row.state === 'concluded') return { result: { skipped: true } };

  const answer = await io.remote('StatsApi', 'summary', { experimentId });
  if (!answer || Number(answer.status) !== 200 || !answer.body) {
    throw new Error('stats service answered ' + (answer ? answer.status : 0));
  }
  const stats = answer.body;
  const variants = Array.isArray(stats.variants) ? stats.variants : [];
  const leader = String(stats.leader || '');

  const lines = [
    'variant,exposures,conversions,rate,zscore,control',
  ];
  for (const item of variants) {
    lines.push([
      String(item.variant || ''),
      Number(item.exposures || 0),
      Number(item.conversions || 0),
      Number(item.rate || 0).toFixed(6),
      Number(item.zscore || 0).toFixed(4),
      item.control === true ? 'yes' : 'no',
    ].join(','));
  }
  lines.push('');
  lines.push('experiment,' + experimentId);
  lines.push('metric,' + String(row.metric || ''));
  lines.push('winner,' + (leader || 'none'));
  lines.push('significant,' + (stats.significant === true ? 'yes' : 'no'));
  lines.push('total_exposures,' + Number(stats.totalExposures || 0));
  lines.push('total_conversions,' + Number(stats.totalConversions || 0));
  const text = lines.join('\n') + '\n';

  const reportKey = 'reports/' + experimentId + '.csv';
  await io.blobPutBytes(reportKey, Buffer.from(text, 'utf8'), 'text/csv; charset=utf-8');
  await io.update('Experiment', experimentId, {
    state: 'concluded',
    winner: leader,
    reportKey,
    concludedAt: new Date().toISOString(),
  });

  await io.mailSend({
    from: 'flags@flagforge.test',
    to: row.ownerEmail,
    subject: 'Experiment concluded: ' + row.name,
    text: 'Experiment ' + row.name + ' (' + experimentId + ') is concluded.\n'
      + 'Winner: ' + (leader || 'none') + ' (significant: ' + (stats.significant === true ? 'yes' : 'no') + ')\n'
      + 'Exposures: ' + Number(stats.totalExposures || 0) + ', conversions: ' + Number(stats.totalConversions || 0) + '\n'
      + 'Report: ' + reportKey + '\n',
  });
  return { result: { concluded: true, winner: leader, reportKey } };
}

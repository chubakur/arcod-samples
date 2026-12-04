// The close snapshots the day's won auctions to S3 and publishes the
// pointer. Python owns the grouping and the CSV; Node owns the rows.
export async function closeDay(input, io) {
  const day = String(input.day || '').trim();
  if (!/^\d{4}-\d{2}-\d{2}$/.test(day)) return { error: 'Invalid' };

  const existing = await io.find('Invoice', { where: { day }, limit: 1 });
  if ((existing.items || []).length > 0) return { error: 'Conflict' };

  const page = await io.find('Auction', { where: { day }, order: 'createdAt asc', limit: 5000 });
  const rows = page.items || [];
  if (rows.length === 0) return { error: 'Invalid' };

  const lines = rows
    .filter((row) => String(row.campaignId || '') !== '')
    .map((row) => JSON.stringify({
      campaignId: String(row.campaignId || ''),
      campaignName: String(row.campaignName || ''),
      advertiserId: String(row.advertiserId || ''),
      advertiserEmail: String(row.advertiserEmail || ''),
      priceCents: Number(row.priceCents || 0),
      clicked: Boolean(row.clicked),
    }));
  const snapshotKey = 'days/' + day + '/auctions.ndjson';
  await io.blobPut(snapshotKey, lines.join(String.fromCharCode(10)) + String.fromCharCode(10), 'application/x-ndjson');
  await io.queuePublish('day_close', { day, snapshotKey });
  return { result: { day, queued: true } };
}

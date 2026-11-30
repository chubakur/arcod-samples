// A scan is both a row and an event. The unique (parcelId, clientScanId) pair
// makes a replayed client call answer the stored scan; the counter moves by
// updateWhere, so two scans cannot lose one increment.
export async function scan(input, io) {
  const parcelId = String(input.id || '');
  const clientScanId = String(input.clientScanId || '').trim();
  const zone = String(input.zone || '').trim();
  const status = String(input.status || '').trim();
  if (!clientScanId || !zone || !status) return { error: 'Invalid' };

  const parcel = await io.fetch('Parcel', parcelId);
  if (!parcel) return { error: 'NotFound' };

  const found = await io.find('Scan', { where: { parcelId, clientScanId }, limit: 1 });
  if (found.items.length > 0) return { result: found.items[0], status: 'existed' };

  const scan = {
    id: await io.new(),
    parcelId,
    clientScanId,
    zone,
    status,
    at: new Date().toISOString(),
  };
  await io.insert('Scan', scan);

  const patch = { scans: { inc: 1 }, status };
  if (status === 'delivered') patch.deliveredAt = scan.at;
  await io.updateWhere('Parcel', { id: parcelId }, patch);

  await io.queuePublish('scan', { parcelId, zone, status });
  if (status === 'delivered') await io.queuePublish('delivered', { parcelId });
  return { result: scan, status: 'created' };
}

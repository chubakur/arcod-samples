// Creates the SQL shipment, writes the JSON snapshot to S3 for the Go
// consumer and returns the row. Temperature is in tenths of a degree.
export async function createShipment(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const roles = Array.isArray(actor.roles) ? actor.roles : [];
  if (!roles.includes('logistics')) return { error: 'Forbidden' };
  const siteId = String(actor.id || '');
  const site = await io.fetch('Site', siteId);
  if (!site) return { error: 'NotFound' };

  const lotCode = String(input.lotCode || '').trim().toUpperCase();
  const product = String(input.product || '').trim();
  const minTempX10 = Number(input.minTempX10);
  const maxTempX10 = Number(input.maxTempX10);
  const units = Number(input.units);
  if (!/^[A-Z0-9-]{4,40}$/.test(lotCode)) return { error: 'Invalid' };
  if (product.length < 2 || product.length > 100) return { error: 'Invalid' };
  if (!Number.isInteger(minTempX10) || minTempX10 < -800 || minTempX10 > 800) return { error: 'Invalid' };
  if (!Number.isInteger(maxTempX10) || maxTempX10 < -800 || maxTempX10 > 800) return { error: 'Invalid' };
  if (maxTempX10 <= minTempX10) return { error: 'Invalid' };
  if (!Number.isInteger(units) || units < 1 || units > 1000000) return { error: 'Invalid' };

  const id = await io.new();
  const now = new Date().toISOString();
  const row = {
    id,
    siteId,
    siteEmail: String(site.email || actor.email || 'site@coldchain.test'),
    lotCode,
    product,
    minTempX10,
    maxTempX10,
    units,
    state: 'in_transit',
    severity: 'none',
    lostUnits: 0,
    batches: 0,
    createdAt: now,
    updatedAt: now,
  };
  await io.insert('Shipment', row);
  const snapshot = {
    id,
    siteId,
    siteEmail: row.siteEmail,
    lotCode,
    product,
    minTempX10,
    maxTempX10,
    units,
    state: 'in_transit',
  };
  await io.blobPut('shipments/' + id + '.json', JSON.stringify(snapshot), 'application/json');
  return { result: row };
}

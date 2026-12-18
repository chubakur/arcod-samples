// A shipper requests wagons. The route must exist and be active; the request
// stays pending until the Go Allocator, Python CarrierDesk and issueInvoice
// finish.
function rfRows(found) {
  return Array.isArray(found) ? found : ((found && found.items) || []);
}

export async function requestFreight(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const roles = Array.isArray(actor.roles) ? actor.roles : [];
  if (!roles.includes('shipper')) return { error: 'Forbidden' };
  const number = String(input.number || '').trim().toUpperCase();
  const shipperEmail = String(input.shipperEmail || '').trim().toLowerCase();
  const shipperName = String(input.shipperName || '').trim();
  const cargo = String(input.cargo || '').trim();
  const routeCode = String(input.routeCode || '').trim().toUpperCase();
  const wagonType = String(input.wagonType || '').trim().toLowerCase();
  const wagons = Number(input.wagons);
  const weightTons = Number(input.weightTons);
  const requestedDate = String(input.requestedDate || '').trim();
  const types = ['boxcar', 'hopper', 'tank', 'platform'];
  if (!/^WR-[0-9]{4}$/.test(number)) return { error: 'Invalid' };
  if (!/^[^@\s]+@[^@\s]+\.[^@\s]+$/.test(shipperEmail)) return { error: 'Invalid' };
  if (shipperName.length < 2 || shipperName.length > 100) return { error: 'Invalid' };
  if (cargo.length < 2 || cargo.length > 100) return { error: 'Invalid' };
  if (!/^RT-[0-9]{3}$/.test(routeCode)) return { error: 'Invalid' };
  if (!types.includes(wagonType)) return { error: 'Invalid' };
  if (!Number.isInteger(wagons) || wagons < 1 || wagons > 30) return { error: 'Invalid' };
  if (!Number.isInteger(weightTons) || weightTons < 1 || weightTons > 80) return { error: 'Invalid' };
  if (!/^[0-9]{4}-[0-9]{2}-[0-9]{2}$/.test(requestedDate)) return { error: 'Invalid' };
  const parsedDate = new Date(requestedDate + 'T00:00:00Z');
  if (Number.isNaN(parsedDate.getTime()) || parsedDate.toISOString().slice(0, 10) !== requestedDate) {
    return { error: 'Invalid' };
  }
  const found = rfRows(await io.find('Route', { where: { code: routeCode }, limit: 1 }));
  if (found.length === 0) return { error: 'Invalid' };
  const routeRow = found[0];
  if (routeRow.active === false) return { error: 'Conflict' };
  const duplicate = rfRows(await io.find('FreightRequest', { where: { number }, limit: 1 }));
  if (duplicate.length > 0) return { error: 'Conflict' };
  const id = await io.new();
  const now = new Date().toISOString();
  const requestKey = 'freight/' + id + '.json';
  const snapshot = {
    requestId: id,
    number,
    shipperEmail,
    shipperName,
    cargo,
    routeCode,
    wagonType,
    wagons,
    weightTons,
    requestedDate,
    originStation: routeRow.originStation,
    destinationStation: routeRow.destinationStation,
    distanceKm: routeRow.distanceKm,
    createdAt: now,
  };
  await io.blobPut(requestKey, JSON.stringify(snapshot), 'application/json');
  const row = {
    id,
    number,
    shipperEmail,
    shipperName,
    cargo,
    routeCode,
    wagonType,
    wagons,
    weightTons,
    requestedDate,
    originStation: routeRow.originStation,
    destinationStation: routeRow.destinationStation,
    distanceKm: routeRow.distanceKm,
    state: 'pending',
    reason: '',
    allocationKey: '',
    pricingKey: '',
    waybillCsvKey: '',
    waybillNo: '',
    rateNo: '',
    wagonSummary: '',
    freightCents: 0,
    surchargeCents: 0,
    vatCents: 0,
    totalCents: 0,
    decidedAt: '',
    createdAt: now,
    updatedAt: now,
  };
  await io.insert('FreightRequest', row);
  await io.updateWhere('Route', { code: routeCode, active: true }, {
    requests: { inc: 1 },
    updatedAt: now,
  });
  await io.queuePublish('wagon_requested', {
    requestId: id,
    requestKey,
    routeCode,
  });
  return {
    result: {
      requestId: id,
      number,
      routeCode,
      state: 'pending',
    },
  };
}

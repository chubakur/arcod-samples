// Dispatcher enters an order. Both WKT points must fall inside an active zone
// (the SQL geometry predicate ST_Contains decides; a point on a shared edge is
// not inside). The order stays pending until the Go Planner and Python Pricer
// chain and finalizeOrder finish.
function coRows(found) {
  return Array.isArray(found) ? found : ((found && found.items) || []);
}

async function coZone(io, point) {
  const found = await io.find('Zone', { where: { boundary: { contains: point } }, limit: 1 });
  const rows = coRows(found);
  return rows.length > 0 ? rows[0] : null;
}

export async function createOrder(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const roles = Array.isArray(actor.roles) ? actor.roles : [];
  if (!roles.includes('dispatcher')) return { error: 'Forbidden' };
  const number = String(input.number || '').trim().toUpperCase();
  const customerEmail = String(input.customerEmail || '').trim().toLowerCase();
  const pickup = String(input.pickup || '').trim();
  const dropoff = String(input.dropoff || '').trim();
  const distanceKm = Number(input.distanceKm);
  const weightKg = Number(input.weightKg);
  const express = input.express === true;
  if (!/^ORD-[0-9]{4}$/.test(number)) return { error: 'Invalid' };
  if (!/^[^@\s]+@[^@\s]+\.[^@\s]+$/.test(customerEmail)) return { error: 'Invalid' };
  if (!Number.isInteger(distanceKm) || distanceKm < 1 || distanceKm > 1000) return { error: 'Invalid' };
  if (!Number.isInteger(weightKg) || weightKg < 1 || weightKg > 200) return { error: 'Invalid' };
  const pickupZone = await coZone(io, pickup);
  if (!pickupZone) return { error: 'Invalid' };
  const dropoffZone = await coZone(io, dropoff);
  if (!dropoffZone) return { error: 'Invalid' };
  if (pickupZone.active === false || dropoffZone.active === false) return { error: 'Conflict' };
  const duplicate = coRows(await io.find('Order', { where: { number }, limit: 1 }));
  if (duplicate.length > 0) return { error: 'Conflict' };
  const id = await io.new();
  const now = new Date().toISOString();
  const orderKey = 'orders/' + id + '.json';
  const snapshot = {
    orderId: id,
    number,
    customerEmail,
    pickup,
    dropoff,
    pickupZone: String(pickupZone.code || ''),
    dropoffZone: String(dropoffZone.code || ''),
    distanceKm,
    weightKg,
    express,
    createdAt: now,
  };
  await io.blobPut(orderKey, JSON.stringify(snapshot), 'application/json');
  const row = {
    id,
    number,
    customerEmail,
    pickup,
    dropoff,
    pickupZone: snapshot.pickupZone,
    dropoffZone: snapshot.dropoffZone,
    distanceKm,
    weightKg,
    express,
    state: 'pending',
    reason: '',
    planKey: '',
    pricingKey: '',
    invoiceCsvKey: '',
    quoteNo: '',
    baseCents: 0,
    distanceCents: 0,
    fuelCents: 0,
    surgeCents: 0,
    tollCents: 0,
    taxCents: 0,
    totalCents: 0,
    pricedAt: '',
    createdAt: now,
    updatedAt: now,
  };
  await io.insert('Order', row);
  await io.queuePublish('order_placed', {
    orderId: id,
    orderKey,
  });
  return {
    result: {
      orderId: id,
      number,
      pickupZone: snapshot.pickupZone,
      dropoffZone: snapshot.dropoffZone,
      state: 'pending',
    },
  };
}
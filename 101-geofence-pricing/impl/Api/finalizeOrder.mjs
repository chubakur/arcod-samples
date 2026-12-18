// Pricer decided the order. pending -> priced/rejected fence keeps the Invoice
// row, zone counters and mail exactly once on redelivery. A missing pricing
// snapshot is an error, so the message is retried instead of silently dropped.
function foRows(found) {
  return Array.isArray(found) ? found : ((found && found.items) || []);
}

export async function finalizeOrder(input, io) {
  const orderId = String(input.orderId || '').trim();
  const pricingKey = String(input.pricingKey || '').trim();
  if (!orderId || !pricingKey) return { ok: false, reason: 'missing_input' };
  const row = await io.fetch('Order', orderId);
  if (!row) return { ok: false, reason: 'order_missing' };
  if (String(row.state || '') !== 'pending') return { ok: true, skipped: true };
  let pricing = null;
  try {
    const raw = await io.blobGet(pricingKey);
    pricing = JSON.parse(raw || '{}');
  } catch (err) {
    return { ok: false, reason: 'pricing_unreadable' };
  }
  if (!pricing || String(pricing.orderId || '') !== orderId) {
    return { ok: false, reason: 'pricing_mismatch' };
  }
  const now = new Date().toISOString();
  const approved = String(pricing.state || '') === 'priced';
  const reason = approved ? '' : String(pricing.reason || input.reason || 'rejected');
  const email = String(pricing.customerEmail || row.customerEmail || '').trim();
  const number = String(pricing.number || row.number || '');
  const zoneCode = String(pricing.zoneCode || row.dropoffZone || '');
  const update = approved ? {
    state: 'priced',
    reason: '',
    pricingKey,
    invoiceCsvKey: String(pricing.csvKey || ''),
    quoteNo: String(pricing.quoteNo || ''),
    baseCents: Number(pricing.baseCents || 0),
    distanceCents: Number(pricing.distanceCents || 0),
    fuelCents: Number(pricing.fuelCents || 0),
    surgeCents: Number(pricing.surgeCents || 0),
    tollCents: Number(pricing.tollCents || 0),
    taxCents: Number(pricing.taxCents || 0),
    totalCents: Number(pricing.totalCents || 0),
    pricedAt: String(pricing.pricedAt || now),
    updatedAt: now,
  } : {
    state: 'rejected',
    reason,
    pricingKey,
    updatedAt: now,
  };
  const fenced = await io.updateWhere('Order', { id: orderId, state: 'pending' }, update);
  if (!fenced || Number(fenced.updated) <= 0) return { ok: true, skipped: true };

  if (approved) {
    const existing = foRows(await io.find('Invoice', { where: { orderId }, limit: 1 }));
    if (existing.length === 0) {
      await io.insert('Invoice', {
        id: 'inv-' + orderId,
        orderId,
        number: 'INV-' + number,
        customerEmail: email,
        zoneCode,
        pickupZone: String(row.pickupZone || ''),
        dropoffZone: String(row.dropoffZone || ''),
        distanceKm: Number(pricing.distanceKm || row.distanceKm || 0),
        baseCents: Number(pricing.baseCents || 0),
        distanceCents: Number(pricing.distanceCents || 0),
        fuelCents: Number(pricing.fuelCents || 0),
        surgeCents: Number(pricing.surgeCents || 0),
        tollCents: Number(pricing.tollCents || 0),
        taxCents: Number(pricing.taxCents || 0),
        totalCents: Number(pricing.totalCents || 0),
        quoteNo: String(pricing.quoteNo || ''),
        csvKey: String(pricing.csvKey || ''),
        createdAt: now,
      });
    }
    await io.updateWhere('Zone', { code: zoneCode }, {
      orders: { inc: 1 },
      revenueCents: { inc: Number(pricing.totalCents || 0) },
      taxCents: { inc: Number(pricing.taxCents || 0) },
      updatedAt: now,
    });
    if (email) {
      await io.mailSend({
        from: 'dispatch@geofence.test',
        to: email,
        subject: 'Order priced: ' + number,
        text: 'Order: ' + number + '\n'
          + 'Zone: ' + zoneCode + ' (' + String(row.pickupZone || '') + ' -> ' + String(row.dropoffZone || '') + ')\n'
          + 'Distance: ' + Number(pricing.distanceKm || row.distanceKm || 0) + ' km; weight: ' + Number(row.weightKg || 0) + ' kg\n'
          + 'Base: ' + Number(pricing.baseCents || 0) + '; distance: ' + Number(pricing.distanceCents || 0)
          + '; fuel: ' + Number(pricing.fuelCents || 0) + '; surge: ' + Number(pricing.surgeCents || 0)
          + '; toll: ' + Number(pricing.tollCents || 0) + '; tax: ' + Number(pricing.taxCents || 0) + ' cents\n'
          + 'Total: ' + Number(pricing.totalCents || 0) + ' cents; quote: ' + String(pricing.quoteNo || '') + '\n',
      });
    }
    return { ok: true, orderId, state: 'priced', totalCents: Number(pricing.totalCents || 0) };
  }

  if (email) {
    await io.mailSend({
      from: 'dispatch@geofence.test',
      to: email,
      subject: 'Order rejected: ' + number,
      text: 'Order: ' + number + '\nZone: ' + zoneCode + '\nReason: ' + reason + '\n',
    });
  }
  return { ok: true, orderId, state: 'rejected', reason };
}
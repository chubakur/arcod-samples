// CarrierDesk priced the allocation. pending -> invoiced/rejected fence keeps
// the Invoice row, route and wagon counters and mail exactly once on
// redelivery. A missing pricing snapshot is an error, so the message is
// retried.
function iiRows(found) {
  return Array.isArray(found) ? found : ((found && found.items) || []);
}

export async function issueInvoice(input, io) {
  const requestId = String(input.requestId || '').trim();
  const pricingKey = String(input.pricingKey || '').trim();
  if (!requestId || !pricingKey) return { ok: false, reason: 'missing_input' };
  const row = await io.fetch('FreightRequest', requestId);
  if (!row) return { ok: false, reason: 'request_missing' };
  if (String(row.state || '') !== 'pending') return { ok: true, skipped: true };
  let pricing = null;
  try {
    const raw = await io.blobGet(pricingKey);
    pricing = JSON.parse(raw || '{}');
  } catch (err) {
    return { ok: false, reason: 'pricing_unreadable' };
  }
  if (!pricing || String(pricing.requestId || '') !== requestId) {
    return { ok: false, reason: 'pricing_mismatch' };
  }
  const now = new Date().toISOString();
  const approved = String(pricing.state || '') === 'invoiced';
  const reason = approved ? '' : String(pricing.reason || input.reason || 'rejected');
  const email = String(pricing.shipperEmail || row.shipperEmail || '').trim();
  const number = String(pricing.number || row.number || '');
  const routeCode = String(pricing.routeCode || row.routeCode || '');
  const wagonType = String(pricing.wagonType || row.wagonType || '');
  const wagons = Number(pricing.wagons || row.wagons || 0);
  const weightTons = Number(pricing.weightTons || row.weightTons || 0);
  const wagonNos = Array.isArray(pricing.wagonNos) ? pricing.wagonNos.map((w) => String(w)) : [];
  const update = approved ? {
    state: 'invoiced',
    reason: '',
    pricingKey,
    waybillCsvKey: String(pricing.csvKey || ''),
    waybillNo: String(pricing.waybillNo || ''),
    rateNo: String(pricing.rateNo || ''),
    wagonSummary: wagonNos.join(','),
    freightCents: Number(pricing.freightCents || 0),
    surchargeCents: Number(pricing.surchargeCents || 0),
    vatCents: Number(pricing.vatCents || 0),
    totalCents: Number(pricing.totalCents || 0),
    decidedAt: String(pricing.decidedAt || now),
    updatedAt: now,
  } : {
    state: 'rejected',
    reason,
    pricingKey,
    updatedAt: now,
  };
  const fenced = await io.updateWhere('FreightRequest', { id: requestId, state: 'pending' }, update);
  if (!fenced || Number(fenced.updated) <= 0) return { ok: true, skipped: true };

  if (approved) {
    const existing = iiRows(await io.find('Invoice', { where: { requestId }, limit: 1 }));
    if (existing.length === 0) {
      await io.insert('Invoice', {
        id: 'inv-' + requestId,
        requestId,
        number: 'INV-' + number,
        shipperEmail: email,
        routeCode,
        wagonType,
        wagons,
        weightTons,
        freightCents: Number(pricing.freightCents || 0),
        surchargeCents: Number(pricing.surchargeCents || 0),
        vatCents: Number(pricing.vatCents || 0),
        totalCents: Number(pricing.totalCents || 0),
        waybillNo: String(pricing.waybillNo || ''),
        rateNo: String(pricing.rateNo || ''),
        csvKey: String(pricing.csvKey || ''),
        createdAt: now,
      });
    }
    await io.updateWhere('Route', { code: routeCode }, {
      invoiced: { inc: 1 },
      shippedTons: { inc: wagons * weightTons },
      billedCents: { inc: Number(pricing.totalCents || 0) },
      updatedAt: now,
    });
    for (const wagonNo of wagonNos) {
      await io.updateWhere('Wagon', { wagonNo }, { trips: { inc: 1 } });
    }
    if (email) {
      await io.mailSend({
        from: 'freight@rail.test',
        to: email,
        subject: 'Invoice issued: ' + number,
        text: 'Request: ' + number + '\n'
          + 'Route: ' + routeCode + ' (' + String(pricing.originStation || row.originStation || '') + ' -> '
          + String(pricing.destinationStation || row.destinationStation || '') + ')\n'
          + 'Wagons: ' + wagons + ' x ' + weightTons + ' t (' + wagonType + '): ' + wagonNos.join(', ') + '\n'
          + 'Freight: ' + Number(pricing.freightCents || 0) + ' cents; surcharge: '
          + Number(pricing.surchargeCents || 0) + '; VAT: ' + Number(pricing.vatCents || 0) + ' cents\n'
          + 'Total: ' + Number(pricing.totalCents || 0) + ' cents; invoice: INV-' + number
          + '; waybill: ' + String(pricing.waybillNo || '') + '\n',
      });
    }
    return { ok: true, requestId, state: 'invoiced', totalCents: Number(pricing.totalCents || 0) };
  }

  if (email) {
    await io.mailSend({
      from: 'freight@rail.test',
      to: email,
      subject: 'Freight rejected: ' + number,
      text: 'Request: ' + number + '\nRoute: ' + routeCode + '\nReason: ' + reason + '\n',
    });
  }
  return { ok: true, requestId, state: 'rejected', reason };
}

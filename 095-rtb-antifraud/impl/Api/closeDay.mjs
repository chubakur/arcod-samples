// Closing the day settles every still-reserved charge of the day, exports the
// events to CSV and writes a signed act (SHA-256 digest + HMAC-SHA256) to S3.
function closeDayRowsOf(found) {
  return Array.isArray(found) ? found : ((found && found.items) || []);
}

export async function closeDay(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const roles = Array.isArray(actor.roles) ? actor.roles : [];
  if (!roles.includes('admin')) return { error: 'Forbidden' };
  const day = String(input.day || '').trim();
  if (!/^\d{4}-\d{2}-\d{2}$/.test(day)) return { error: 'Invalid' };
  const existing = closeDayRowsOf(await io.find('Act', { where: { day }, limit: 1 }));
  if (existing.length > 0) return { error: 'Conflict' };
  const now = new Date().toISOString();

  const reserved = closeDayRowsOf(await io.find('Charge', { where: { day, state: 'reserved' }, limit: 5000 }));
  for (const charge of reserved) {
    const moved = await io.updateWhere('Charge', {
      id: String(charge.id),
      state: 'reserved',
    }, { state: 'settled', settledAt: now });
    if (moved && Number(moved.updated) > 0) {
      await io.updateWhere('Advertiser', { id: String(charge.advertiserId) }, {
        reservedCents: { inc: -Number(charge.amountCents || 0) },
        updatedAt: now,
      });
      await io.updateWhere('Event', { id: String(charge.eventId) }, {
        chargeState: 'settled',
        updatedAt: now,
      });
    }
  }

  const events = closeDayRowsOf(await io.find('Event', {
    where: { day },
    order: 'occurredAt asc',
    limit: 5000,
  }));
  const charges = closeDayRowsOf(await io.find('Charge', {
    where: { day },
    order: 'createdAt asc',
    limit: 5000,
  }));

  let impressions = 0;
  let clicks = 0;
  let fraudEvents = 0;
  let settledCents = 0;
  let declinedCents = 0;
  for (const row of events) {
    const state = String(row.state || '');
    if (state === 'fraud') {
      fraudEvents += 1;
      continue;
    }
    if (state === 'valid') {
      if (String(row.kind) === 'impression') impressions += 1;
      if (String(row.kind) === 'click') clicks += 1;
    }
  }
  for (const charge of charges) {
    const state = String(charge.state || '');
    if (state === 'settled') settledCents += Number(charge.amountCents || 0);
    else if (state === 'declined') declinedCents += Number(charge.amountCents || 0);
  }

  const header = 'eventId,auctionId,campaignId,advertiserId,kind,userId,priceCents,amountCents,state,chargeState,reasons,occurredAt';
  const lines = [header];
  for (const row of events) {
    const reasons = String(row.reasons || '').replace(/"/g, '""');
    lines.push([
      String(row.id || ''),
      String(row.auctionId || ''),
      String(row.campaignId || ''),
      String(row.advertiserId || ''),
      String(row.kind || ''),
      String(row.userId || ''),
      Number(row.priceCents || 0),
      Number(row.amountCents || 0),
      String(row.state || ''),
      String(row.chargeState || ''),
      '"' + reasons + '"',
      String(row.occurredAt || ''),
    ].join(','));
  }
  const csvKey = 'days/' + day + '/export.csv';
  await io.blobPut(csvKey, lines.join(String.fromCharCode(10)) + String.fromCharCode(10), 'text/csv');

  const payload = JSON.stringify({
    day,
    impressions,
    clicks,
    fraudEvents,
    eventCount: events.length,
    settledCents,
    declinedCents,
  });
  const digest = await io.digest('sha256', payload);
  const signature = await io.hmac('sha256', 'rtb-clearing-act-key-v1', payload);
  const actId = await io.new();
  const actKey = 'days/' + day + '/act.json';
  await io.blobPut(actKey, JSON.stringify({
    id: actId,
    day,
    impressions,
    clicks,
    fraudEvents,
    eventCount: events.length,
    settledCents,
    declinedCents,
    digest,
    signature,
    algorithm: 'hmac-sha256',
    csvKey,
    generatedAt: now,
    payload,
  }), 'application/json');

  const row = {
    id: actId,
    day,
    impressions,
    clicks,
    fraudEvents,
    eventCount: events.length,
    settledCents,
    declinedCents,
    digest,
    signature,
    actKey,
    csvKey,
    createdAt: now,
  };
  await io.insert('Act', row);
  return { result: { day, actId, actKey, csvKey, signature } };
}

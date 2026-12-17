// Clearing produced the allocation. The queued -> decision fence keeps the
// Allocation row and season counters exactly once on redelivery.
function postRowsOf(found) {
  return Array.isArray(found) ? found : ((found && found.items) || []);
}

export async function postAllocation(input, io) {
  const requestId = String(input.requestId || '').trim();
  const seasonId = String(input.seasonId || '').trim();
  if (!requestId || !seasonId) return { ok: false, reason: 'missing_input' };
  const allocationStatus = String(input.allocationStatus || 'waitlisted');
  const grantedSlots = Number(input.grantedSlots || 0);
  const priority = String(input.priority || 'new');
  const reason = String(input.reason || '');
  const runway = String(input.runway || '');
  const slotCode = String(input.slotCode || '');
  const chargeCents = Number(input.chargeCents || 0);
  const priorityScore = Number(input.priorityScore || 0);
  const checkedKey = String(input.checkedKey || '');
  const allocationKey = String(input.allocationKey || '');
  const csvKey = String(input.csvKey || '');
  const now = new Date().toISOString();

  const row = await io.fetch('SlotRequest', requestId);
  if (!row) return { ok: false, reason: 'request_missing' };
  const fenced = await io.updateWhere('SlotRequest', { id: requestId, state: 'queued' }, {
    state: allocationStatus,
    grantedSlots,
    allocationStatus,
    reason,
    runway,
    slotCode,
    chargeCents,
    checkedKey,
    allocationKey,
    csvKey,
    updatedAt: now,
  });
  if (!fenced || Number(fenced.updated) <= 0) return { ok: true, skipped: true };

  const existing = postRowsOf(await io.find('Allocation', { where: { requestId }, limit: 1 }));
  if (existing.length === 0) {
    await io.insert('Allocation', {
      id: 'al-' + requestId,
      requestId,
      seasonId,
      airportId: String(input.airportId || ''),
      airportCode: String(input.airportCode || ''),
      airlineId: String(input.airlineId || ''),
      airlineEmail: String(input.airlineEmail || ''),
      airlineCode: String(input.airlineCode || ''),
      flightNumber: String(input.flightNumber || ''),
      hour: Number(input.hour || 0),
      requestedSlots: Number(input.requestedSlots || 0),
      grantedSlots,
      allocationStatus,
      priority,
      reason,
      runway,
      slotCode,
      chargeCents,
      priorityScore,
      checkedKey,
      allocationKey,
      csvKey,
      createdAt: now,
    });
  }

  await io.updateWhere('Season', { id: seasonId }, {
    requests: { inc: 1 },
    grantedSlots: { inc: grantedSlots },
    waitlisted: { inc: allocationStatus === 'waitlisted' ? 1 : 0 },
    rejected: { inc: allocationStatus === 'rejected' ? 1 : 0 },
    updatedAt: now,
  });

  const email = String(input.airlineEmail || '').trim();
  if (email) {
    await io.mailSend({
      from: 'slots@airport.test',
      to: email,
      subject: 'Slot decision: ' + String(input.flightNumber || requestId) + ' ' + allocationStatus,
      text: 'Airline: ' + String(input.airlineCode || '') + '\\n'
        + 'Season: ' + seasonId + '\\n'
        + 'Flight: ' + String(input.flightNumber || '') + ' at ' + String(input.hour || 0) + ':00' + '\\n'
        + 'Requested slots: ' + String(input.requestedSlots || 0) + '; granted: ' + grantedSlots + '\\n'
        + 'Decision: ' + allocationStatus + ' (' + reason + ')' + '\\n'
        + 'Priority: ' + priority + ' (score ' + priorityScore + ')' + '\\n'
        + 'Runway: ' + runway + '; slot code: ' + slotCode + '\\n'
        + 'Charge: ' + chargeCents + ' cents' + '\\n',
    });
  }
  return { ok: true, requestId, allocationStatus, grantedSlots, chargeCents };
}

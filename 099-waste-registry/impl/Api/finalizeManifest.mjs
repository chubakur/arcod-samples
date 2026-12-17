// Monitor issued the disposal ticket. The queued -> state fence keeps the
// Disposal row, site counters and decision mail exactly once on redelivery.
function rowsOf(found) {
  return Array.isArray(found) ? found : ((found && found.items) || []);
}

export async function finalizeManifest(input, io) {
  const manifestId = String(input.manifestId || '').trim();
  const siteId = String(input.siteId || '').trim();
  if (!manifestId || !siteId) return { ok: false, reason: 'missing_input' };
  const state = String(input.state || 'rejected');
  const acceptedKg = Number(input.acceptedKg || 0);
  const rejectedKg = Number(input.rejectedKg || 0);
  const reason = String(input.reason || '');
  const ticketNo = String(input.ticketNo || '');
  const gate = String(input.gate || '');
  const levyCents = Number(input.levyCents || 0);
  const feeCents = Number(input.feeCents || 0);
  const checkedKey = String(input.checkedKey || '');
  const ticketKey = String(input.ticketKey || '');
  const csvKey = String(input.csvKey || '');
  const now = new Date().toISOString();

  const row = await io.fetch('Manifest', manifestId);
  if (!row) return { ok: false, reason: 'manifest_missing' };
  const fenced = await io.updateWhere('Manifest', { id: manifestId, state: 'queued' }, {
    state,
    acceptedKg,
    rejectedKg,
    reason,
    ticketNo,
    gate,
    levyCents,
    feeCents,
    checkedKey,
    ticketKey,
    csvKey,
    updatedAt: now,
  });
  if (!fenced || Number(fenced.updated) <= 0) return { ok: true, skipped: true };

  const existing = rowsOf(await io.find('Disposal', { where: { manifestId }, limit: 1 }));
  if (existing.length === 0) {
    await io.insert('Disposal', {
      id: 'dp-' + manifestId,
      manifestId,
      siteId,
      siteCode: String(input.siteCode || ''),
      carrierId: String(input.carrierId || ''),
      carrierEmail: String(input.carrierEmail || ''),
      carrierCode: String(input.carrierCode || ''),
      reference: String(input.reference || ''),
      wasteClass: String(input.wasteClass || ''),
      weightKg: Number(input.weightKg || 0),
      acceptedKg,
      rejectedKg,
      state,
      reason,
      ticketNo,
      gate,
      levyCents,
      feeCents,
      checkedKey,
      ticketKey,
      csvKey,
      createdAt: now,
    });
  }

  await io.updateWhere('Site', { id: siteId }, {
    manifests: { inc: 1 },
    acceptedKg: { inc: acceptedKg },
    rejectedKg: { inc: rejectedKg },
    feeCents: { inc: feeCents },
    updatedAt: now,
  });

  const email = String(input.carrierEmail || '').trim();
  if (email) {
    await io.mailSend({
      from: 'registry@waste.test',
      to: email,
      subject: 'Waste manifest decision: ' + String(input.reference || manifestId) + ' ' + state,
      text: 'Hauler: ' + String(input.carrierCode || '') + '\n'
        + 'Site: ' + String(input.siteCode || '') + ' (' + siteId + ')\n'
        + 'Manifest: ' + String(input.reference || '') + ' class ' + String(input.wasteClass || '') + '\n'
        + 'Weight: ' + String(input.weightKg || 0) + ' kg; accepted: ' + acceptedKg
        + ' kg; rejected: ' + rejectedKg + ' kg\n'
        + 'Decision: ' + state + ' (' + reason + ')\n'
        + 'Ticket: ' + ticketNo + ' gate ' + gate + '; levy: ' + levyCents + ' cents\n'
        + 'Fee: ' + feeCents + ' cents\n',
    });
  }
  return { ok: true, manifestId, state, acceptedKg, rejectedKg, feeCents };
}

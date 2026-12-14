function readObject(raw) {
  if (raw == null) return '';
  if (typeof raw === 'string') return raw;
  return Buffer.from(raw).toString('utf8');
}

function finalizeRows(found) {
  return Array.isArray(found) ? found : ((found && found.items) || []);
}

export async function finalizeAuction(input, io) {
  const auctionId = String(input.auctionId || '');
  const clearingKey = String(input.clearingKey || '');
  if (!auctionId || !clearingKey) return { ok: false, reason: 'missing_input' };

  const auction = await io.fetch('Auction', auctionId);
  if (!auction) return { ok: false, reason: 'auction_missing' };
  if (String(auction.state) === 'awarded') return { ok: true, skipped: true };

  const doc = JSON.parse(readObject(await io.blobGetBytes(clearingKey)) || '{}');
  const lots = Array.isArray(doc.lots) ? doc.lots : [];
  const existing = finalizeRows(await io.find('License', { where: { auctionId }, limit: 200 }));
  const have = new Set(existing.map((row) => String(row.lotId)));
  const now = new Date().toISOString();

  for (const lot of lots) {
    const lotId = String(lot.lotId || '');
    if (!lotId) continue;
    if (String(lot.state) !== 'awarded') {
      await io.update('Lot', lotId, { state: 'unsold', winner: '', clearingCents: 0 });
      continue;
    }
    const bidder = String(lot.bidder || '');
    const clearing = Number(lot.clearingCents || 0);
    const blockCode = String(lot.blockCode || '');

    if (!have.has(lotId)) {
      const reply = await io.remote('RadioRegistry', 'register', {
        auctionId,
        lotId,
        blockCode,
        holder: bidder,
        lowMhz: Number(lot.lowMhz || 0),
        highMhz: Number(lot.highMhz || 0),
      });
      const status = Number((reply || {}).status || 0);
      const body = (reply && reply.body) || {};
      if (status < 200 || status >= 300 || !body.accepted || !body.reference) {
        throw new Error('registry registration failed: status ' + status + ' ' + String(body.reason || ''));
      }
      const license = {
        id: await io.new(),
        auctionId,
        lotId,
        blockCode,
        holder: bidder,
        holderEmail: String(lot.bidderEmail || '').toLowerCase(),
        lowMhz: Number(lot.lowMhz || 0),
        highMhz: Number(lot.highMhz || 0),
        priceCents: clearing,
        annualFeeCents: Number(lot.annualFeeCents || 0),
        termYears: Number(doc.termYears || 5),
        registryRef: String(body.reference),
        state: 'active',
        createdAt: now,
      };
      await io.insert('License', license);
      await io.mailSend({
        from: 'auctions@spectrum.test',
        to: license.holderEmail,
        subject: 'Spectrum licence ' + blockCode + ' awarded',
        text: 'You won block ' + blockCode + ' (' + Number(lot.lowMhz || 0) + '-' + Number(lot.highMhz || 0) + ' MHz) for '
          + (clearing / 100).toFixed(2) + ' EUR.' + String.fromCharCode(10)
          + 'Annual fee: ' + (Number(lot.annualFeeCents || 0) / 100).toFixed(2) + ' EUR, term '
          + Number(doc.termYears || 5) + ' years.' + String.fromCharCode(10)
          + 'Registry reference: ' + String(body.reference) + String.fromCharCode(10),
      });
      have.add(lotId);
    }

    await io.update('Lot', lotId, { state: 'awarded', winner: bidder, clearingCents: clearing });
    await io.olapAppend('AuctionMetric', {
      id: auctionId + ':' + lotId,
      auctionId,
      lotId,
      winner: bidder,
      clearingCents: clearing,
      validBids: Number(lot.validCount || 0),
      disqualified: Number(lot.disqualified || 0),
      at: now,
    });
  }

  await io.update('Auction', auctionId, { state: 'awarded' });
  return { ok: true, auctionId, licenses: Number(doc.licenseCount || 0), totalCents: Number(doc.totalCents || 0) };
}

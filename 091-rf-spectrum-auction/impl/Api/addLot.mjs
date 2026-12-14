function addLotView(lot) {
  return {
    id: String(lot.id),
    auctionId: String(lot.auctionId),
    blockCode: String(lot.blockCode),
    lowMhz: Number(lot.lowMhz || 0),
    highMhz: Number(lot.highMhz || 0),
    reserveCents: Number(lot.reserveCents || 0),
    state: String(lot.state),
    winner: String(lot.winner || ''),
    clearingCents: Number(lot.clearingCents || 0),
  };
}

export async function addLot(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const roles = Array.isArray(actor.roles) ? actor.roles : [];
  if (!roles.includes('regulator')) return { error: 'Forbidden' };

  const auctionId = String(input.auctionId || '');
  const blockCode = String(input.blockCode || '').trim();
  const lowMhz = Number(input.lowMhz);
  const highMhz = Number(input.highMhz);
  const reserveCents = Number(input.reserveCents);
  if (!auctionId) return { error: 'Invalid' };
  if (!/^[0-9]{2,4}-[0-9]{2,4}$/.test(blockCode)) return { error: 'Invalid' };
  if (!Number.isInteger(lowMhz) || !Number.isInteger(highMhz) || lowMhz < 1 || highMhz <= lowMhz) {
    return { error: 'Invalid' };
  }
  if (!Number.isInteger(reserveCents) || reserveCents < 0) return { error: 'Invalid' };

  const auction = await io.fetch('Auction', auctionId);
  if (!auction) return { error: 'NotFound' };
  if (String(auction.state) !== 'open') return { error: 'Conflict' };

  const found = await io.find('Lot', { where: { auctionId, blockCode }, limit: 1 });
  const rows = Array.isArray(found) ? found : ((found && found.items) || []);
  if (rows.length > 0) return { error: 'Conflict' };

  const lot = {
    id: await io.new(),
    auctionId,
    blockCode,
    lowMhz,
    highMhz,
    reserveCents,
    state: 'open',
    winner: '',
    clearingCents: 0,
    createdAt: new Date().toISOString(),
  };
  await io.insert('Lot', lot);
  return { result: addLotView(lot) };
}

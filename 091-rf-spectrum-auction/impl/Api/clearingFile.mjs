export async function clearingFile(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const roles = Array.isArray(actor.roles) ? actor.roles : [];
  if (!roles.includes('regulator') && !roles.includes('auditor')) return { error: 'Forbidden' };
  const auctionId = String(input.auctionId || '');
  const row = await io.fetch('Auction', auctionId);
  if (!row) return { error: 'NotFound' };
  const bytes = await io.blobGetBytes('clearing/' + auctionId + '.csv');
  if (!bytes || bytes.length === 0) return { error: 'NotFound' };
  return { result: bytes };
}

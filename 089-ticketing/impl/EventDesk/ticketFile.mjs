// The ticket is the object Python wrote. It is served as a file, so the smoke
// test can prove the S3 round trip through both runtimes.
export async function ticketFile(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const roles = Array.isArray(actor.roles) ? actor.roles : [];
  const ticketId = String(input.ticketId || '');
  const row = await io.fetch('Ticket', ticketId);
  if (!row) return { error: 'NotFound' };
  if (!roles.includes('operator') && String(row.buyerEmail) !== String(actor.email || '')) {
    return { error: 'Forbidden' };
  }
  const bytes = await io.blobGetBytes(String(row.ticketKey));
  if (!bytes) return { error: 'NotFound' };
  return { result: bytes };
}

// The sender's clientRef is the idempotency key. The first call creates the
// parcel and its label object; a repeat returns the same row with 200.
export async function create(input, io) {
  const clientRef = String(input.clientRef || '').trim();
  const sender = String(input.sender || '').trim();
  const email = String(input.email || '').trim();
  const zone = String(input.zone || '').trim();
  const codCents = Number(input.codCents);

  if (!clientRef || clientRef.length > 80) return { error: 'Invalid' };
  if (!sender || !zone) return { error: 'Invalid' };
  if (!/^[^@\s]+@[^@\s]+\.[^@\s]+$/.test(email)) return { error: 'Invalid' };
  if (!Number.isInteger(codCents) || codCents < 0 || codCents > 100000000) return { error: 'Invalid' };

  const found = await io.find('Parcel', { where: { clientRef }, limit: 1 });
  if (found.items.length > 0) return { result: found.items[0], status: 'existed' };

  const id = await io.new();
  const createdAt = new Date().toISOString();
  const label = [
    'PARCEL ' + id,
    'sender: ' + sender,
    'zone: ' + zone,
    'cod: ' + codCents + ' cents',
    'ref: ' + clientRef,
    '',
  ].join('\n');
  await io.blobPutBytes('labels/' + id + '.txt', Buffer.from(label, 'utf8'), 'text/plain');

  const parcel = {
    id,
    clientRef,
    sender,
    email,
    zone,
    codCents,
    status: 'created',
    scans: 0,
    createdAt,
    deliveredAt: null,
    notifiedAt: null,
  };
  await io.insert('Parcel', parcel);
  return { result: parcel, status: 'created' };
}

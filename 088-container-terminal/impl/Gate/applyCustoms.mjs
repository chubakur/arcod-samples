// Python decided. A release books the duty invoice (duty from the customs
// desk, handling by the box size) and mails the consignee; a hold stops at the
// container. A redelivery finds the customs state already set and skips.
export async function applyCustoms(input, io) {
  const containerId = String(input.containerId || '');
  const row = await io.fetch('Container', containerId);
  if (!row) return { ok: false, reason: 'container_missing' };
  const customs = String(row.customs || '');
  if (customs === 'released' || customs === 'hold') return { ok: false, skipped: true };

  const released = Boolean(input.released);
  const reference = String(input.reference || '');
  if (!released) {
    await io.update('Container', containerId, { customs: 'hold' });
    return { ok: true, released: false, reference };
  }

  const dutyCents = Number(input.dutyCents || 0);
  const handlingCents = Number(row.size) === 40 ? 18000 : 12000;
  const totalCents = dutyCents + handlingCents;
  const invoiceId = String(await io.new());
  const now = new Date().toISOString();
  await io.insert('Invoice', {
    id: invoiceId,
    containerId,
    containerCode: String(row.code),
    dutyCents,
    handlingCents,
    totalCents,
    csvKey: String(input.csvKey || ''),
    reference,
    createdAt: now,
  });
  await io.update('Container', containerId, { customs: 'released', invoiceId });
  if (row.consigneeEmail) {
    await io.mailSend({
      from: 'billing@terminal.test',
      to: String(row.consigneeEmail),
      subject: 'Container ' + String(row.code) + ' cleared: ' + totalCents + ' cents',
      text: 'Container ' + String(row.code) + ' was released by customs.' + String.fromCharCode(10)
        + 'Duty ' + dutyCents + ' cents, handling ' + handlingCents + ' cents, total '
        + totalCents + ' cents.' + String.fromCharCode(10)
        + 'Customs reference: ' + reference + String.fromCharCode(10),
    });
  }
  return { ok: true, released: true, invoiceId, totalCents };
}

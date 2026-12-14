// The guard refused the CSV before any money moved. The batch keeps its reason
// and the distributor gets one mail; a redelivery of the same rejection is a
// no-op.
export async function markRejected(input, io) {
  const batchId = String(input.batchId || '');
  const reason = String(input.reason || 'invalid usage file').slice(0, 300);
  const batch = await io.fetch('Batch', batchId);
  if (!batch) return { ok: false, reason: 'batch_missing' };
  if (String(batch.state) === 'rejected') return { ok: true, skipped: true };

  await io.update('Batch', batchId, { state: 'rejected', rejected: 1 });
  const to = String(batch.distributorEmail || '');
  if (to) {
    await io.mailSend({
      from: 'royalties@clearing.test',
      to,
      subject: 'Usage batch rejected — ' + String(batch.period),
      text: 'Batch ' + batchId + ' for ' + String(batch.period) + ' was rejected.'
        + String.fromCharCode(10) + 'Reason: ' + reason + String.fromCharCode(10),
    });
  }
  return { ok: true, batchId };
}

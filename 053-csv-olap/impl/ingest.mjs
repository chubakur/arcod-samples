// The consumer owns the CSV format: order_id,region,amount,at. A bad line is
// counted and skipped, the rest is appended one row at a time. Append is
// at-least-once, so a redelivered message writes the same rows again; the
// report counts DISTINCT orderId and stays right (sum does not, and the
// README says so).
const HEADER = 'order_id,region,amount,at';

export async function ingest(input, io) {
  const id = String(input.uploadId || '');
  const upload = await io.fetch('Upload', id);
  if (!upload) return { result: false };

  const now = Math.floor(Date.now() / 1000);
  const text = await io.blobGet(upload.key);
  if (text == null) {
    await io.update('Upload', id, { status: 'failed', doneAt: now });
    return { result: false };
  }

  const all = String(text).replace(/^\uFEFF/, '').split(/\r?\n/).filter((line) => line.trim().length > 0);
  const header = all.length > 0 ? all[0].toLowerCase().replace(/\s+/g, '') : '';
  if (header !== HEADER) {
    await io.update('Upload', id, { status: 'failed', doneAt: now });
    return { result: false };
  }

  let lines = 0;
  let failed = 0;
  for (let i = 1; i < all.length; i++) {
    const parts = all[i].split(',');
    if (parts.length !== 4) { failed++; continue; }
    const orderId = parts[0].trim();
    const region = parts[1].trim();
    const amount = Number(parts[2].trim());
    const when = new Date(parts[3].trim());
    if (!orderId || !region || !Number.isInteger(amount) || amount < 0 || Number.isNaN(when.getTime())) {
      failed++;
      continue;
    }
    await io.olapAppend('OrderEvent', {
      id: id + ':' + orderId,
      uploadId: id,
      orderId,
      region,
      amount,
      at: when.toISOString(),
    });
    lines++;
  }

  await io.update('Upload', id, { status: 'done', lines, failed, doneAt: now });
  return { result: { lines, failed } };
}

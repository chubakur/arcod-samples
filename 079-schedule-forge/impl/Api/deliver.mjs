// One batch, one gateway call. A non-2xx answer is not thrown away: while
// attempts remain the job republishes itself through the broker's delayed
// queue, so the wait is durable and survives a restart. Only the last attempt
// reports a terminal failure, and that is what the Go collector counts.
export async function deliver(input, io) {
  const runId = String(input.runId || '');
  const index = Number(input.index);
  const key = String(input.key || '');
  const channel = String(input.channel || '');
  const attempt = Number(input.attempt || 1);
  const maxAttempts = Number(input.maxAttempts || 1);
  if (!runId || !key || !Number.isInteger(index) || index < 0) {
    return { result: { skipped: true } };
  }

  const id = runId + '-' + String(index).padStart(3, '0');
  const existing = await io.fetch('DeliveryBatch', id);
  const payload = await io.blobGet(key);
  const bytes = Buffer.byteLength(payload || '', 'utf8');
  if (!payload) {
    await io.queuePublish('batch_done', { runId, index, ok: false, attempt });
    return { result: { skipped: true } };
  }

  let httpStatus = 0;
  let accepted = false;
  try {
    const reply = await io.remote('SinkApi', 'deliver', {
      channel,
      runId,
      index,
      attempt,
      payload,
    });
    httpStatus = Number((reply && reply.status) || 0);
    const body = (reply && reply.body) || {};
    accepted = httpStatus >= 200 && httpStatus < 300 && body.accepted !== false;
  } catch (err) {
    httpStatus = 0;
    accepted = false;
  }

  if (!existing) {
    await io.insert('DeliveryBatch', {
      id,
      runId,
      index,
      phase: accepted ? 'delivered' : 'retrying',
      attempts: attempt,
      httpStatus,
      bytes,
    });
  } else {
    await io.updateWhere('DeliveryBatch', { id }, {
      phase: accepted ? 'delivered' : 'retrying',
      attempts: attempt,
      httpStatus,
      bytes,
    });
  }

  if (!accepted && attempt < maxAttempts) {
    await io.queuePublishLater('batch_requested', {
      runId,
      index,
      key,
      channel,
      attempt: attempt + 1,
      maxAttempts,
    }, 2);
    return { result: { retrying: true, attempt, httpStatus } };
  }

  if (!accepted) {
    await io.updateWhere('DeliveryBatch', { id }, { phase: 'failed' });
    await io.queuePublish('batch_done', { runId, index, ok: false, attempt });
    return { result: { ok: false, attempt, httpStatus } };
  }

  await io.queuePublish('batch_done', { runId, index, ok: true, attempt });
  return { result: { ok: true, attempt, httpStatus, bytes } };
}

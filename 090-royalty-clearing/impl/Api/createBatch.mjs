// The usage file is a base64 bytes parameter. Node keeps the raw bytes in S3
// and freezes the rate card next to it: the Go guard and the Python settler
// never read SQL, so a later split edit cannot reprice an already-ingested
// period.
const PERIOD = /^[0-9]{4}-(0[1-9]|1[0-2])$/;

function view(batch) {
  return {
    id: String(batch.id),
    period: String(batch.period),
    clientBatchId: String(batch.clientBatchId),
    lineCount: Number(batch.lineCount || 0),
    included: Number(batch.included || 0),
    unmatched: Number(batch.unmatched || 0),
    rejected: Number(batch.rejected || 0),
    grossCents: Number(batch.grossCents || 0),
    state: String(batch.state),
    createdAt: String(batch.createdAt),
  };
}

async function findBatch(io, clientBatchId) {
  const found = await io.find('Batch', { where: { clientBatchId }, limit: 1 });
  return (Array.isArray(found) ? found[0] : ((found && found.items) || [])[0]);
}

export async function createBatch(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const roles = Array.isArray(actor.roles) ? actor.roles : [];
  if (!roles.includes('distributor')) return { error: 'Forbidden' };

  const period = String(input.period || '').trim();
  const clientBatchId = String(input.clientBatchId || '').trim();
  const filename = String(input.filename || 'usage.csv').replace(/[^A-Za-z0-9._-]/g, '_').slice(0, 60);
  if (!PERIOD.test(period)) return { error: 'Invalid' };
  if (clientBatchId.length < 4 || clientBatchId.length > 80) return { error: 'Invalid' };

  const existing = await findBatch(io, clientBatchId);
  if (existing) {
    if (String(existing.state) === 'uploaded') {
      await io.queuePublish('usage_uploaded', {
        batchId: String(existing.id),
        period,
        csvKey: String(existing.sourceKey),
        ratesKey: String(existing.ratesKey),
      });
    }
    return { result: view(existing) };
  }

  const content = Buffer.from(String(input.content || ''), 'base64');
  if (content.length < 8 || content.length > 2 * 1024 * 1024) return { error: 'Invalid' };
  const csv = content.toString('utf8');
  const first = csv.split(/[\r\n]/, 1)[0].trim().toLowerCase();
  if (first !== 'isrc,plays,territory,grosscents') return { error: 'Invalid' };

  const found = await io.find('Work', { where: { state: 'active' }, limit: 1000 });
  const works = Array.isArray(found) ? found : ((found && found.items) || []);
  if (works.length === 0) return { error: 'Invalid' };

  const rates = {};
  for (const work of works) {
    rates[String(work.isrc)] = {
      workId: String(work.id),
      writer: String(work.writer),
      writerEmail: String(work.writerEmail),
      publisher: String(work.publisher),
      publisherEmail: String(work.publisherEmail),
      writerBps: Number(work.writerBps),
      publisherBps: Number(work.publisherBps),
    };
  }

  const id = await io.new();
  const sourceKey = 'usage/' + id + '/' + filename;
  const ratesKey = 'rates/' + id + '.json';
  try {
    await io.blobPutBytes(sourceKey, content, 'text/csv');
    await io.blobPut(ratesKey, JSON.stringify(rates), 'application/json');
  } catch (err) {
    return { error: 'Unavailable' };
  }

  const batch = {
    id,
    period,
    clientBatchId,
    sourceKey,
    ratesKey,
    lineCount: 0,
    included: 0,
    unmatched: 0,
    rejected: 0,
    grossCents: 0,
    distributorEmail: String(actor.email || 'distributor@royalty.test'),
    state: 'uploaded',
    createdAt: new Date().toISOString(),
  };
  await io.insert('Batch', batch);
  await io.queuePublish('usage_uploaded', { batchId: id, period, csvKey: sourceKey, ratesKey });
  return { result: view(batch) };
}

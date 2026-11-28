// The HTTP body ends at the object store: the CSV is written once, the row
// names it, and the consumer re-reads it after a restart. The answer is the
// queued row, not a parse that would keep the request open.
export async function submit(input, io) {
  const name = String(input.name || '').trim();
  const body = String(input.body == null ? '' : input.body);
  if (!name || name.length > 120) return { error: 'Invalid' };
  if (body.length < 1 || body.length > 1048576) return { error: 'Invalid' };

  const id = await io.new();
  const upload = {
    id,
    key: 'uploads/' + id + '.csv',
    name,
    status: 'queued',
    size: body.length,
    lines: 0,
    failed: 0,
    createdAt: Math.floor(Date.now() / 1000),
    doneAt: null,
  };

  await io.insert('Upload', upload);
  await io.blobPut(upload.key, body, 'text/csv; charset=utf-8');
  await io.queuePublish('ingest', id);
  return { result: upload };
}

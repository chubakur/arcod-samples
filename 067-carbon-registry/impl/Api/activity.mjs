// What the archive consumer actually appended, read back from ClickHouse:
// the queue -> job -> OLAP chain is what this endpoint proves.
export async function activity(input, io) {
  const actor = await io.actor();
  const projectId = String(input.projectId || '');
  const project = await io.remote('LedgerApi', 'project', { projectId });
  if (project.status === 404 || !project.body) return { error: 'NotFound' };
  if (project.body.ownerId !== actor.id) return { error: 'Forbidden' };

  const rows = await io.olapSelect('Activity', {
    where: { projectId },
    groupBy: ['kind'],
    metrics: [{ name: 'tons', op: 'sum', field: 'quantity' }],
    order: 'kind asc',
    limit: 10,
  });
  let retired = 0;
  let transferred = 0;
  let total = 0;
  for (const entry of rows) {
    const kind = String(entry.kind || '');
    const tons = Number(entry.tons || 0);
    total += tons;
    if (kind === 'retire') retired += tons;
    if (kind === 'transfer') transferred += tons;
  }
  return { result: { projectId, retired, transferred, rows: total } };
}

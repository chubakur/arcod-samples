export async function myBatches(input, io) {
  const actor = await io.actor();
  const found = actor.admin
    ? await io.find('Batch', {})
    : await io.find('Batch', { where: { ownerId: actor.id } });
  const rows = found.items.slice().sort((a, b) => String(b.createdAt).localeCompare(String(a.createdAt)));
  return { result: rows };
}

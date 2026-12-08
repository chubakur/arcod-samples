// Python wrote the fatigue CSV to S3; the door only reads it back as a file.
export async function report(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const rotationId = String(input.rotationId || '');
  const row = await io.fetch('Rotation', rotationId);
  if (!row) return { error: 'NotFound' };
  const bytes = await io.blobGetBytes('reports/' + rotationId + '.csv');
  if (!bytes) return { error: 'Conflict' };
  return { result: bytes };
}

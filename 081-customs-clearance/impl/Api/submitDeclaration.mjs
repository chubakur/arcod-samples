// The door does not price anything: it freezes the line batch into the
// message so the Go consumer can work without a second SQL client.
export async function submitDeclaration(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const declarationId = String(input.declarationId || '');
  const declaration = await io.fetch('Declaration', declarationId);
  if (!declaration) return { error: 'NotFound' };
  if (declaration.brokerId !== actor.id) return { error: 'Forbidden' };
  if (declaration.status !== 'draft') return { error: 'Conflict' };

  const found = await io.find('DeclarationLine', { where: { declarationId }, limit: 200 });
  const lines = (found && found.items) || [];
  if (lines.length === 0) return { error: 'Invalid' };

  const batch = lines.map((line) => ({
    id: line.id,
    description: line.description,
    sku: line.sku,
    qty: Number(line.qty),
    unitValueCents: Number(line.unitValueCents),
    weightGrams: Number(line.weightGrams),
    originCountry: line.originCountry,
  }));
  const now = new Date().toISOString();
  await io.update('Declaration', declarationId, { status: 'submitted', updatedAt: now });
  await io.queuePublish('declaration_submitted', {
    declarationId,
    linesJson: JSON.stringify(batch),
    pricedAt: now,
  });
  return { result: { id: declarationId, status: 'submitted', lines: lines.length } };
}

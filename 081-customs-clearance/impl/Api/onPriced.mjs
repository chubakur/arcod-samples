// Go priced the lines. The totals land on the declaration, the snapshot goes
// to S3 and Python screens the party. A redelivery after the status moved on
// is a no-op.
export async function onPriced(input, io) {
  const declarationId = String(input.declarationId || '');
  const declaration = await io.fetch('Declaration', declarationId);
  if (!declaration) return { result: { ok: false } };
  if (declaration.status !== 'submitted') return { result: { ok: true, skipped: true } };

  const now = new Date().toISOString();
  await io.update('Declaration', declarationId, {
    dutyCents: Number(input.dutyCents || 0),
    vatCents: Number(input.vatCents || 0),
    status: 'priced',
    updatedAt: now,
  });

  const found = await io.find('DeclarationLine', { where: { declarationId }, limit: 200 });
  const lines = ((found && found.items) || []).map((line) => ({
    id: line.id,
    sku: line.sku,
    description: line.description,
    qty: Number(line.qty),
    unitValueCents: Number(line.unitValueCents),
    originCountry: line.originCountry,
  }));
  const snapshotKey = 'screen/' + declarationId + '.json';
  await io.blobPut(snapshotKey, JSON.stringify({
    declarationId,
    importer: declaration.importer,
    originCountry: declaration.originCountry,
    lines,
  }), 'application/json');
  await io.queuePublish('screening_requested', {
    declarationId,
    snapshotKey,
    partiesKey: 'parties/denied.json',
  });
  return { result: { ok: true, lines: lines.length, snapshotKey } };
}
